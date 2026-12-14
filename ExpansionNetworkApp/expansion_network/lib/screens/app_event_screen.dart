import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import '../analytics/expansion_analytics.dart';
import '../models/app_event.dart';
import '../services/app_event_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/user_profile_modal.dart';

/// Longest chat message the rules accept.
const int kAppEventMaxMessageLength = 2000;

/// In-app event — the livestream with its chat (`/live/:eventId`).
///
/// Locked until `opens_at`; then follows the event's phase: waiting → the
/// YouTube stream (live) → speed-networking breakouts (pushes the member's
/// breakout room once per round) → ended.
class AppEventScreen extends StatefulWidget {
  const AppEventScreen({super.key, required this.eventId});

  final String eventId;

  @override
  State<AppEventScreen> createState() => _AppEventScreenState();
}

class _AppEventScreenState extends State<AppEventScreen> {
  final _repo = AppEventRepository();
  final _text = TextEditingController();

  StreamSubscription<AppEvent?>? _eventSub;
  AppEvent? _event;
  bool _eventLoaded = false;

  /// Before opening: drives the countdown and notices `opens_at` passing.
  Timer? _ticker;
  DateTime _now = DateTime.now();

  bool _presenceHeld = false;
  bool _openedLogged = false;
  Timer? _countTimer;
  int? _present;

  Stream<List<AppEventMessage>>? _messages;
  StreamSubscription<List<AppEventRoom>>? _roomsSub;
  List<AppEventRoom> _myRooms = const [];

  /// The breakout round whose room was already pushed (once per round).
  int _pushedRound = 0;

  YoutubePlayerController? _yt;
  String? _ytVideoId;

  bool _sending = false;

  String? get _me => FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    _eventSub = _repo.watchEvent(widget.eventId).listen(
      (e) {
        if (!mounted) return;
        setState(() {
          _event = e;
          _eventLoaded = true;
        });
        _sync();
      },
      onError: (Object _) {
        // Draft or missing events are unreadable for members: show the
        // locked state rather than an error.
        if (!mounted) return;
        setState(() {
          _event = null;
          _eventLoaded = true;
        });
        _sync();
      },
    );
  }

  @override
  void dispose() {
    unawaited(_eventSub?.cancel());
    unawaited(_roomsSub?.cancel());
    _ticker?.cancel();
    _countTimer?.cancel();
    if (_presenceHeld) AppEventPresence.instance.release(widget.eventId);
    _closePlayer();
    _text.dispose();
    super.dispose();
  }

  bool get _isOpen => _event?.isOpen(_now) ?? false;

  /// Brings timers, presence, subscriptions, the player and the breakout
  /// hand-off in line with the current event state.
  void _sync() {
    _now = DateTime.now();
    final e = _event;
    final open = _isOpen;

    // Countdown ticker while a known event is still locked.
    if (e != null && !open) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
        if (_isOpen) _sync();
      });
    } else {
      _ticker?.cancel();
      _ticker = null;
    }

    final active = open && e!.phase != AppEventPhase.ended;
    if (active && !_presenceHeld) {
      _presenceHeld = true;
      AppEventPresence.instance.acquire(widget.eventId);
      // First count once this member's own heartbeat has landed.
      _countTimer = Timer(const Duration(seconds: 3), () {
        unawaited(_refreshCount());
        _countTimer = Timer.periodic(kAppEventHeartbeatInterval, (_) => unawaited(_refreshCount()));
      });
    } else if (!active && _presenceHeld) {
      _presenceHeld = false;
      AppEventPresence.instance.release(widget.eventId);
      _countTimer?.cancel();
      _countTimer = null;
    }

    if (open) {
      if (!_openedLogged) {
        _openedLogged = true;
        unawaited(ExpansionAnalytics.log('app_event_opened', sourceScreen: 'app_event', entityId: widget.eventId));
      }
      _messages ??= _repo.watchMessages(widget.eventId);
      final me = _me;
      if (_roomsSub == null && me != null) {
        _roomsSub = _repo.watchMyRooms(widget.eventId, me).listen(
          (rooms) {
            if (!mounted) return;
            setState(() => _myRooms = rooms);
            _sync();
          },
          onError: (Object _) {},
        );
      }
    }

    // The player exists only while the stream is the thing on screen, so
    // it never plays on under a breakout room.
    final videoId = open && e!.phase == AppEventPhase.live ? e.youtubeVideoId : null;
    if (videoId != _ytVideoId) {
      _closePlayer();
      if (videoId != null) {
        _ytVideoId = videoId;
        _yt = YoutubePlayerController.fromVideoId(
          videoId: videoId,
          autoPlay: true,
          params: const YoutubePlayerParams(showControls: true, showFullscreenButton: true),
        );
      }
    }

    // Breakouts: go to this round's room, once.
    if (open && e!.phase == AppEventPhase.breakouts) {
      final room = _currentRoom;
      if (room != null && _pushedRound != e.breakoutRound) {
        _pushedRound = e.breakoutRound;
        WidgetsBinding.instance.addPostFrameCallback((_) => _openRoom(room.id));
      }
    }
  }

  /// The member's open room for the current breakout round, if any.
  AppEventRoom? get _currentRoom {
    final e = _event;
    if (e == null || e.phase != AppEventPhase.breakouts) return null;
    for (final r in _myRooms) {
      if (r.round == e.breakoutRound && r.isOpen) return r;
    }
    return null;
  }

  Future<void> _openRoom(String roomId) async {
    if (!mounted) return;
    await context.push('/live/${widget.eventId}/room/$roomId');
    if (mounted) setState(() => _now = DateTime.now());
  }

  void _closePlayer() {
    final yt = _yt;
    _yt = null;
    _ytVideoId = null;
    if (yt != null) unawaited(yt.close());
  }

  Future<void> _refreshCount() async {
    try {
      final n = await _repo.countPresent(widget.eventId);
      if (mounted) setState(() => _present = n);
    } catch (_) {
      // Leave the last count up.
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    if (text.length > kAppEventMaxMessageLength) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Messages can be up to 2,000 characters.')),
      );
      return;
    }
    setState(() => _sending = true);
    try {
      await _repo.sendMessage(eventId: widget.eventId, text: text).timeout(const Duration(seconds: 12));
      _text.clear();
      unawaited(ExpansionAnalytics.log('app_event_chat_sent', sourceScreen: 'app_event', entityId: widget.eventId));
    } on TimeoutException {
      // Queued locally; it will send when the connection recovers.
      _text.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(appEventErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final e = _event;
    if (!_eventLoaded) {
      return XrPage(child: Column(children: [_header(null), const XrLoading()]));
    }
    if (e == null || !_isOpen) return _locked(e);
    if (e.phase == AppEventPhase.ended) return _ended(e);

    final me = _me;
    return XrPage(
      child: Column(
        children: [
          _header(e),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
            child: AspectRatio(aspectRatio: 16 / 9, child: _videoSlot(e)),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: AppEventChatList(
              stream: _messages,
              me: me,
              showAuthors: true,
              emptyText: 'Say hi — everyone in the event sees this chat.',
            ),
          ),
          XrComposer(
            children: [
              Expanded(
                child: XrComposerField(
                  controller: _text,
                  hint: 'Chat with everyone…',
                  onSubmitted: (_) => _send(),
                ),
              ),
              AppEventSendButton(sending: _sending, onTap: _send),
            ],
          ),
        ],
      ),
    );
  }

  Widget _header(AppEvent? e) {
    final open = e != null && _isOpen && e.phase != AppEventPhase.ended;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
      child: XrBackBar(
        title: open ? e.title : '',
        trailing: open && _present != null
            ? XrTag('${_present!} here', icon: 'users', compact: true)
            : null,
      ),
    );
  }

  Widget _videoSlot(AppEvent e) {
    switch (e.phase) {
      case AppEventPhase.waiting:
        return const _SlotPanel(
          eyebrow: 'In-app event',
          title: 'We’ll start soon',
          body: 'The stream will appear here when we go live. Say hi in the chat while you wait.',
        );
      case AppEventPhase.live:
        final yt = _yt;
        if (yt == null) {
          return const _SlotPanel(
            eyebrow: 'Live',
            dot: true,
            title: 'Stream starting…',
            body: 'Hang tight — the stream will appear here in a moment.',
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(Xr.rChip),
          child: YoutubePlayer(
            key: ValueKey<String>(_ytVideoId ?? ''),
            controller: yt,
            aspectRatio: 16 / 9,
            backgroundColor: Colors.black,
          ),
        );
      case AppEventPhase.breakouts:
        final room = _currentRoom;
        if (room != null) {
          return _SlotPanel(
            eyebrow: 'Speed networking',
            dot: true,
            title: 'Your breakout room is open',
            action: XrPill(
              label: 'Back to your room',
              small: true,
              kind: XrPillKind.white,
              onPressed: () => _openRoom(room.id),
            ),
          );
        }
        return const _SlotPanel(
          eyebrow: 'Speed networking',
          dot: true,
          title: 'Speed networking in progress',
          body: 'You’ll be matched next round. Stay here — the chat is still open.',
        );
      case AppEventPhase.ended:
        return const SizedBox.shrink();
    }
  }

  Widget _locked(AppEvent? e) {
    final opensAt = e?.opensAt;
    final published = e?.isPublished ?? false;
    final left = opensAt?.difference(_now);
    return XrPage(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
        children: [
          const XrBackBar(),
          XrPanel(
            glow: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    XrIcon('lock', size: 14, color: Xr.accentText),
                    SizedBox(width: 8),
                    Expanded(child: XrEyebrow('In-app event')),
                  ],
                ),
                const SizedBox(height: 12),
                Text(e?.title ?? 'This event isn’t open yet', style: Xr.headline),
                const SizedBox(height: 12),
                if (published && opensAt != null) ...[
                  Text('Opens ${formatAppEventOpensLong(opensAt)}', style: Xr.strongSmall),
                  if (left != null && !left.isNegative) ...[
                    const SizedBox(height: 16),
                    Text(
                      formatAppEventCountdown(left),
                      style: Xr.h2.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    const SizedBox(height: 2),
                    const Text('until doors open', style: Xr.caption),
                  ],
                ] else
                  const Text('Check back soon — we’ll open the doors before it starts.', style: Xr.bodyText),
                if ((e?.description ?? '').isNotEmpty) ...[
                  const XrHair(),
                  Text(e!.description, style: Xr.bodyText),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _ended(AppEvent e) {
    return XrPage(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
        children: [
          const XrBackBar(),
          XrPanel(
            glow: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const XrEyebrow('In-app event'),
                const SizedBox(height: 12),
                const Text('Thanks for joining', style: Xr.headline),
                const SizedBox(height: 8),
                Text(e.title, style: Xr.strongSmall),
                const SizedBox(height: 12),
                const Text(
                  'Anyone you chose to keep chatting with is waiting in Messages.',
                  style: Xr.bodyText,
                ),
                const SizedBox(height: 18),
                XrPill(
                  label: 'Go to Messages',
                  icon: 'msg',
                  kind: XrPillKind.white,
                  small: true,
                  onPressed: () => context.go('/commons/messages'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A panel filling the 16:9 video slot when there is no stream to show.
class _SlotPanel extends StatelessWidget {
  const _SlotPanel({required this.eyebrow, required this.title, this.body, this.dot = false, this.action});

  final String eyebrow;
  final String title;
  final String? body;
  final bool dot;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return XrPanel(
      glow: true,
      padding: const EdgeInsets.all(18),
      child: SizedBox.expand(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              XrEyebrow(eyebrow, dot: dot),
              const SizedBox(height: 10),
              Text(title, style: Xr.h2),
              if (body != null) ...[
                const SizedBox(height: 8),
                Text(body!, style: Xr.bodyText),
              ],
              if (action != null) ...[const SizedBox(height: 14), action!],
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared with the breakout screen
// ---------------------------------------------------------------------------

/// Chat transcript, newest at the bottom (just above the composer).
/// [showAuthors] puts the sender's avatar and name on others' messages (the
/// livestream chat); breakout rooms are small enough to go without.
class AppEventChatList extends StatelessWidget {
  const AppEventChatList({
    super.key,
    required this.stream,
    required this.me,
    required this.emptyText,
    this.showAuthors = false,
    this.nameOf,
  });

  final Stream<List<AppEventMessage>>? stream;
  final String? me;
  final String emptyText;
  final bool showAuthors;

  /// Fallback name lookup for messages without `author_name`.
  final String Function(String uid)? nameOf;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<AppEventMessage>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
            children: [XrEmpty(appEventErrorText(snap.error!))],
          );
        }
        final list = snap.data ?? const <AppEventMessage>[];
        if (list.isEmpty && snap.connectionState == ConnectionState.waiting) return const XrLoading();
        if (list.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
              child: Text(emptyText, textAlign: TextAlign.center, style: Xr.caption),
            ),
          );
        }
        final items = <Widget>[];
        for (var i = 0; i < list.length; i++) {
          final m = list[i];
          final prev = i == 0 ? null : list[i - 1];
          final mine = m.senderId == me;
          // Group consecutive messages from one sender under one name.
          final showName = showAuthors && !mine && prev?.senderId != m.senderId;
          items.add(
            Padding(
              padding: EdgeInsets.only(bottom: 8, top: showName && i > 0 ? 6 : 0),
              child: _item(context, m, mine, showName),
            ),
          );
        }
        return ListView(
          reverse: true,
          padding: const EdgeInsets.fromLTRB(Xr.gutter, 8, Xr.gutter, 8),
          children: items.reversed.toList(),
        );
      },
    );
  }

  Widget _item(BuildContext context, AppEventMessage m, bool mine, bool showName) {
    final bubble = XrBubble(mine: mine, child: Text(m.text));
    if (mine) return Align(alignment: Alignment.centerRight, child: bubble);
    if (!showAuthors) return Align(alignment: Alignment.centerLeft, child: bubble);
    final name = m.authorName ?? nameOf?.call(m.senderId) ?? 'Member';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: XrAvatarSize.xs.px,
          child: showName
              ? Semantics(
                  button: true,
                  label: 'View $name’s profile',
                  child: GestureDetector(
                    onTap: () => showUserProfileModal(context, userId: m.senderId),
                    child: XrAvatar(photoUrl: m.authorPhoto, name: name, seed: m.senderId, size: XrAvatarSize.xs),
                  ),
                )
              : null,
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showName)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3, left: 2),
                  child: Text(name, style: Xr.captionPlain, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              bubble,
            ],
          ),
        ),
      ],
    );
  }
}

/// Composer send — accent round `.icon-btn`; a spinner while sending.
class AppEventSendButton extends StatelessWidget {
  const AppEventSendButton({super.key, required this.sending, required this.onTap, this.enabled = true});

  final bool sending;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (sending) {
      return Container(
        width: 40,
        height: 40,
        decoration: const BoxDecoration(color: Xr.accent, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
      );
    }
    return Semantics(
      label: 'Send',
      button: true,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : .4,
        child: XrIconButton(icon: 'send', round: true, filled: Xr.accent, tooltip: 'Send', onTap: enabled ? onTap : null),
      ),
    );
  }
}

/// "Wednesday, Feb 18 · 6:00 PM"
String formatAppEventOpensLong(DateTime d) =>
    '${DateFormat('EEEE, MMM d').format(d)} · ${DateFormat('h:mm a').format(d)}';

/// "Feb 18 · 6:00 PM"
String formatAppEventOpensShort(DateTime d) =>
    '${DateFormat('MMM d').format(d)} · ${DateFormat('h:mm a').format(d)}';

/// "12d 04:12:09", or "04:12:09" under a day.
String formatAppEventCountdown(Duration left) {
  String two(int n) => n.toString().padLeft(2, '0');
  final d = left.inDays;
  final hms = '${two(left.inHours % 24)}:${two(left.inMinutes % 60)}:${two(left.inSeconds % 60)}';
  return d > 0 ? '${d}d $hms' : hms;
}

/// A readable message for a failed write or callable.
String appEventErrorText(Object e) {
  if (e is StateError) return e.message;
  if (e is FirebaseException) return e.message ?? 'Something went wrong. Try again.';
  return '$e';
}
