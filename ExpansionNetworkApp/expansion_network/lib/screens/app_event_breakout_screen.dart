import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/app_event.dart';
import '../services/app_event_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/user_profile_modal.dart';
import 'app_event_screen.dart';

/// A speed-networking breakout room (`/live/:eventId/room/:roomId`): who
/// you're paired with and why, a countdown, the room chat, and "Continue
/// chatting" (mutual opt-in opens a DM). Returns to the livestream when the
/// room closes or the event leaves the breakouts phase.
class AppEventBreakoutScreen extends StatefulWidget {
  const AppEventBreakoutScreen({super.key, required this.eventId, required this.roomId});

  final String eventId;
  final String roomId;

  @override
  State<AppEventBreakoutScreen> createState() => _AppEventBreakoutScreenState();
}

class _AppEventBreakoutScreenState extends State<AppEventBreakoutScreen> {
  final _repo = AppEventRepository();
  final _text = TextEditingController();

  late final Stream<List<AppEventMessage>> _messages = _repo.watchRoomMessages(widget.eventId, widget.roomId);
  StreamSubscription<AppEvent?>? _eventSub;
  StreamSubscription<AppEventRoom?>? _roomSub;
  AppEvent? _event;
  AppEventRoom? _room;
  bool _roomLoaded = false;
  Object? _roomError;

  Timer? _ticker;
  DateTime _now = DateTime.now();

  bool _sending = false;
  bool _continuing = false;

  /// Set once the room is over; the screen leaves as soon as it is on top.
  bool _leaving = false;
  bool _left = false;

  String? get _me => FirebaseAuth.instance.currentUser?.uid;

  @override
  void initState() {
    super.initState();
    AppEventPresence.instance.acquire(widget.eventId);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _eventSub = _repo.watchEvent(widget.eventId).listen(
      (e) {
        if (!mounted) return;
        setState(() => _event = e);
        _checkOver();
      },
      onError: (Object _) {},
    );
    _roomSub = _repo.watchRoom(widget.eventId, widget.roomId).listen(
      (r) {
        if (!mounted) return;
        setState(() {
          _room = r;
          _roomLoaded = true;
          _roomError = null;
        });
        _checkOver();
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() {
          _roomLoaded = true;
          _roomError = e;
        });
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('app_event_breakout_joined', sourceScreen: 'app_event', entityId: widget.eventId));
    });
  }

  @override
  void dispose() {
    AppEventPresence.instance.release(widget.eventId);
    _ticker?.cancel();
    unawaited(_eventSub?.cancel());
    unawaited(_roomSub?.cancel());
    _text.dispose();
    super.dispose();
  }

  /// The room is over once it is closed (or gone) or the admin has ended
  /// breakouts for the event.
  void _checkOver() {
    final e = _event;
    final over = (_roomLoaded && (_room == null || !_room!.isOpen)) || (e != null && e.phase != AppEventPhase.breakouts);
    if (over && !_leaving) setState(() => _leaving = true);
  }

  /// Back to the livestream. When something (a profile, a DM) is open on
  /// top, waits until this screen is showing again so it never pops that.
  void _backToStream() {
    if (_left || !mounted) return;
    _left = true;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/live/${widget.eventId}');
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
      await _repo
          .sendRoomMessage(eventId: widget.eventId, roomId: widget.roomId, text: text)
          .timeout(const Duration(seconds: 12));
      _text.clear();
      unawaited(ExpansionAnalytics.log('app_event_chat_sent', sourceScreen: 'app_event', entityId: widget.eventId));
    } on TimeoutException {
      _text.clear();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(appEventErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _continue() async {
    if (_continuing) return;
    setState(() => _continuing = true);
    unawaited(ExpansionAnalytics.log('app_event_continue_clicked', sourceScreen: 'app_event', entityId: widget.eventId));
    try {
      final res = await _repo.continueChat(eventId: widget.eventId, roomId: widget.roomId);
      if (mounted && res.mutual) showXrToast(context, 'You’re connected — keep chatting in Messages');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(appEventErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
  }

  // -------------------------------------------------------------------------
  // Build
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_leaving && !_left && (ModalRoute.of(context)?.isCurrent ?? true)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _backToStream());
    }
    final me = _me;
    final room = _room;
    if (me == null || room == null) {
      return XrPage(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          child: Column(
            children: [
              XrBackBar(onBack: _backToStream),
              if (!_roomLoaded)
                const XrLoading()
              else
                XrEmpty(
                  _roomError != null ? appEventErrorText(_roomError!) : 'This breakout room has closed.',
                  action: XrPill(label: 'Back to the stream', small: true, kind: XrPillKind.white, onPressed: _backToStream),
                ),
            ],
          ),
        ),
      );
    }

    final partners = room.partnersOf(me);
    final open = room.isOpen;
    return XrPage(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            child: XrBackBar(onBack: _backToStream, titleWidget: _partnersTitle(room, partners)),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .38),
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
              child: _infoPanel(room, me, partners),
            ),
          ),
          Expanded(
            child: AppEventChatList(
              stream: _messages,
              me: me,
              emptyText: 'Start with hello — say what you’re working on.',
            ),
          ),
          XrComposer(
            children: [
              Expanded(
                child: XrComposerField(
                  controller: _text,
                  enabled: open,
                  hint: open ? 'Message ${_firstName(room.nameOf(partners.isEmpty ? me : partners.first))}…' : 'This room has closed',
                  onSubmitted: (_) => _send(),
                ),
              ),
              AppEventSendButton(sending: _sending, onTap: _send, enabled: open),
            ],
          ),
        ],
      ),
    );
  }

  Widget _partnersTitle(AppEventRoom room, List<String> partners) {
    final single = partners.length == 1;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < partners.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Flexible(
              child: Semantics(
                button: true,
                label: 'View ${room.nameOf(partners[i])}’s profile',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => showUserProfileModal(context, userId: partners[i]),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      XrAvatar(
                        photoUrl: room.photoOf(partners[i]),
                        name: room.nameOf(partners[i]),
                        seed: partners[i],
                        size: XrAvatarSize.sm,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          single ? room.nameOf(partners[i]) : _firstName(room.nameOf(partners[i])),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontFamily: Xr.font, fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoPanel(AppEventRoom room, String me, List<String> partners) {
    final endsAt = room.endsAt ?? _event?.breakoutEndsAt;
    final left = endsAt?.difference(_now);
    final timeUp = left != null && left.inSeconds <= 0;
    return XrPanel(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: XrEyebrow('Speed networking · Round ${room.round}', dot: room.isOpen)),
              if (left != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const XrIcon('clock', size: 14, color: Xr.muted),
                    const SizedBox(width: 6),
                    Text(
                      timeUp ? '00:00' : _mmss(left),
                      style: Xr.strongSmall.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ],
                ),
            ],
          ),
          if (timeUp) ...[
            const SizedBox(height: 10),
            const Text('Time’s up — wrap up, we’ll be back on the stream shortly.', style: Xr.strongSmall),
          ],
          const XrSerifCap('Why you should chat'),
          for (final p in partners) ...[
            if (partners.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(room.nameOf(p), style: Xr.listTitle),
              ),
            for (final line in room.whyFor(me, p))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: XrIcon('spark', size: 13, color: Xr.accentText),
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(line, style: Xr.bodyText)),
                  ],
                ),
              ),
            if (partners.length > 1) const SizedBox(height: 6),
          ],
          const XrHair(margin: EdgeInsets.only(top: 8, bottom: 14)),
          _continueSection(room, me, partners),
        ],
      ),
    );
  }

  Widget _continueSection(AppEventRoom room, String me, List<String> partners) {
    final iWant = room.continueUids.contains(me);
    final connected = iWant ? partners.where(room.continueUids.contains).toList() : const <String>[];
    if (connected.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('You’re connected — this chat continues in Messages.', style: Xr.strongSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in connected)
                XrPill(
                  label: 'Message ${_firstName(room.nameOf(p))}',
                  icon: 'msg',
                  small: true,
                  kind: XrPillKind.white,
                  onPressed: () => context.push('/messages/direct/$p'),
                ),
            ],
          ),
        ],
      );
    }
    if (iWant) {
      final who = partners.length == 1 ? _firstName(room.nameOf(partners.first)) : 'one of them';
      return Text(
        'You’d like to keep chatting. If $who taps it too, this conversation moves to Messages.',
        style: Xr.bodyText,
      );
    }
    return Row(
      children: [
        const Expanded(
          child: Text('Want to keep talking after the round?', style: Xr.bodyText),
        ),
        const SizedBox(width: 10),
        XrPill(
          label: 'Continue chatting',
          small: true,
          busy: _continuing,
          onPressed: _continue,
        ),
      ],
    );
  }

  static String _mmss(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _firstName(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    return parts.isEmpty || parts.first.isEmpty ? 'them' : parts.first;
  }
}
