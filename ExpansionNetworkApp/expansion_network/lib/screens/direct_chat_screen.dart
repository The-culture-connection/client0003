import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../analytics/expansion_analytics.dart';
import '../models/dm_message.dart';
import '../profile/profile_utils.dart';
import '../services/dm_repository.dart';
import '../services/user_profile_repository.dart';
import '../widgets/expansion_back.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/messaging_attachment_preview.dart';
import '../widgets/user_profile_modal.dart';

/// 1:1 chat — Expansion redesign mockup `VIEWS.chat` + the long-press
/// `menu()`.
class DirectChatScreen extends StatefulWidget {
  const DirectChatScreen({
    super.key,
    required this.userId,
    this.initialAttachmentType,
    this.initialAttachmentId,
  });

  final String userId;
  final String? initialAttachmentType;
  final String? initialAttachmentId;

  @override
  State<DirectChatScreen> createState() => _DirectChatScreenState();
}

class _DirectChatScreenState extends State<DirectChatScreen> {
  /// Long-press reaction palette. Five is plenty.
  static const List<String> _reactionEmojis = ['❤️', '👍', '😂', '🔥', '🙏'];

  static const _attachable = ['job', 'skill', 'event'];

  final _controller = TextEditingController();
  final _dm = DmRepository();
  final _users = UserProfileRepository();
  String? _pendingAttachType;
  String? _pendingAttachId;
  bool _sending = false;
  bool _messagesStreamErrorLogged = false;

  /// Partner's name / photo from `users/{uid}` for the header avatar.
  String _partnerName = 'Member';
  String? _partnerPhoto;

  @override
  void initState() {
    super.initState();
    _pendingAttachType = widget.initialAttachmentType;
    _pendingAttachId = widget.initialAttachmentId;
    // Opening the thread counts as reading it — clears the Mortarverse
    // "conversation waiting" badge for this thread.
    unawaited(_dm.markThreadRead(partnerUid: widget.userId));
    unawaited(
      _users.getUserDoc(widget.userId).then((d) {
        if (!mounted || d == null) return;
        final name = profileDisplayName(d).trim();
        setState(() {
          _partnerName = name.isNotEmpty ? name : 'Member';
          _partnerPhoto = profileString(d['photo_url']);
        });
      }).catchError((Object _) {}),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log(
          'direct_chat_started',
          entityId: widget.userId,
          sourceScreen: 'direct_chat',
          attachmentType: widget.initialAttachmentType,
        ),
      );
    });
  }

  @override
  void dispose() {
    // Anything that arrived while the screen was open has been seen too.
    unawaited(_dm.markThreadRead(partnerUid: widget.userId));
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      // Firestore writes only complete on SERVER ack — on a flaky connection
      // the commit future can hang indefinitely ("send msg just spinning").
      // The message is queued locally either way, so cap the wait.
      await _dm
          .sendMessage(
            partnerUid: widget.userId,
            text: text,
            attachmentType: _pendingAttachType,
            attachmentId: _pendingAttachId,
          )
          .timeout(const Duration(seconds: 12));
      unawaited(ExpansionAnalytics.log(
        'direct_chat_message_sent',
        entityId: widget.userId,
        sourceScreen: 'direct_chat',
        attachmentType: _pendingAttachType,
        extra: <String, Object?>{'attachment_id': _pendingAttachId ?? ''},
      ));
      _controller.clear();
      if (mounted) {
        setState(() {
          _pendingAttachType = null;
          _pendingAttachId = null;
        });
      }
    } on TimeoutException {
      // The write is queued and will sync when the connection recovers —
      // don't leave the user stuck on a spinner.
      _controller.clear();
      if (mounted) {
        setState(() {
          _pendingAttachType = null;
          _pendingAttachId = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Slow connection — your message will send as soon as you\'re back online.',
            ),
          ),
        );
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'direct_chat_message_send_failed',
          entityId: widget.userId,
          sourceScreen: 'direct_chat',
          extra: ExpansionAnalytics.errorExtras(e, code: 'send_message'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleReaction(String threadId, DmMessage m, String emoji) async {
    try {
      // Same rationale as _send's timeout: the write is queued locally either
      // way, so never leave the UI waiting on a flaky connection.
      await _dm
          .toggleReaction(threadId: threadId, messageId: m.id, emoji: emoji)
          .timeout(const Duration(seconds: 12));
      unawaited(ExpansionAnalytics.log(
        'direct_chat_message_reaction_toggled',
        entityId: widget.userId,
        sourceScreen: 'direct_chat',
      ));
    } on TimeoutException {
      // Queued offline — the stream will reflect it when the write lands.
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'direct_chat_message_reaction_failed',
          entityId: widget.userId,
          sourceScreen: 'direct_chat',
          extra: ExpansionAnalytics.errorExtras(e, code: 'toggle_reaction'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn\'t update your reaction. Try again.')),
        );
      }
    }
  }

  /// Long-press `.menu`: the five reactions (picking your current one again
  /// removes it) and Copy.
  void _showMessageMenu(String threadId, DmMessage m) {
    unawaited(
      showXrMenu(
        context,
        emojis: _reactionEmojis,
        onEmoji: (emoji) => unawaited(_toggleReaction(threadId, m, emoji)),
        items: [
          XrMenuItem(
            icon: 'copy',
            label: 'Copy',
            onTap: () async {
              await Clipboard.setData(ClipboardData(text: m.text));
              if (mounted) showXrToast(context, 'Copied');
            },
          ),
        ],
      ),
    );
  }

  /// `.rx` text: each distinct emoji, with a count when more than one person
  /// picked it.
  static String? _reactionLabel(DmMessage m) {
    if (m.reactions.isEmpty) return null;
    final counts = <String, int>{};
    for (final emoji in m.reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    return counts.entries.map((e) => e.value > 1 ? '${e.key} ${e.value}' : e.key).join(' ');
  }

  /// `.sysmsg` time label: `Today 4:12 PM`, `Yesterday 9:03 AM`,
  /// `Mon 4:12 PM`, `Dec 9, 4:12 PM`, `Dec 9, 2025`.
  static String _sysTime(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diffDays = today.difference(day).inDays;
    final t = DateFormat('h:mm a').format(d);
    if (diffDays == 0) return 'Today $t';
    if (diffDays == 1) return 'Yesterday $t';
    if (diffDays < 7 && diffDays > 0) return '${DateFormat('EEE').format(d)} $t';
    if (d.year == now.year) return '${DateFormat('MMM d').format(d)}, $t';
    return DateFormat('MMM d, y').format(d);
  }

  /// A separator goes above the first message and wherever the day changes
  /// or an hour has passed since the previous message.
  static bool _needsSeparator(DmMessage? prev, DmMessage m) {
    final at = m.createdAt;
    if (at == null) return false;
    final before = prev?.createdAt;
    if (before == null) return prev == null;
    return at.year != before.year ||
        at.month != before.month ||
        at.day != before.day ||
        at.difference(before).inMinutes >= 60;
  }

  void _back() {
    // A push notification or match flow can land here with no stack to pop
    // ("stuck in the direct messenger") — fall back to the messages inbox.
    backToExpansion(context);
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
      child: XrBackBar(
        onBack: _back,
        titleWidget: Center(
          child: Semantics(
            button: true,
            label: 'View $_partnerName\'s profile',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => showUserProfileModal(context, userId: widget.userId),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  XrAvatar(photoUrl: _partnerPhoto, name: _partnerName, seed: widget.userId, size: XrAvatarSize.sm),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      _partnerName,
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
      ),
    );
  }

  Widget _pendingAttachment() {
    return Container(
      color: const Color(0xE6000000),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('This message will include the card below.', style: Xr.captionPlain),
              ),
              XrPill(
                label: 'Remove',
                kind: XrPillKind.ghost,
                small: true,
                onPressed: () => setState(() {
                  _pendingAttachType = null;
                  _pendingAttachId = null;
                }),
              ),
            ],
          ),
          const SizedBox(height: 8),
          MessagingAttachmentPreview(
            attachmentType: _pendingAttachType!,
            attachmentId: _pendingAttachId!,
            compact: true,
          ),
        ],
      ),
    );
  }

  Widget _messageItem(String threadId, DmMessage m, bool mine) {
    final hasAttachment =
        m.attachmentType != null && m.attachmentId != null && _attachable.contains(m.attachmentType);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (hasAttachment)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .76),
                child: MessagingAttachmentPreview(
                  attachmentType: m.attachmentType!,
                  attachmentId: m.attachmentId!,
                  compact: true,
                ),
              ),
            ),
          GestureDetector(
            onLongPress: () => _showMessageMenu(threadId, m),
            child: XrBubble(mine: mine, reaction: _reactionLabel(m), child: Text(m.text)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) {
      return XrPage(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          child: Column(
            children: [
              XrBackBar(onBack: _back),
              const XrEmpty('Sign in to chat.'),
            ],
          ),
        ),
      );
    }
    final threadId = dmThreadIdForUsers(me, widget.userId);
    final firstName = _partnerName.trim().split(RegExp(r'\s+')).first;
    final showPending =
        _pendingAttachType != null && _pendingAttachId != null && _attachable.contains(_pendingAttachType);

    return XrPage(
      child: Column(
        children: [
          _header(),
          Expanded(
            child: StreamBuilder<List<DmMessage>>(
              stream: _dm.watchMessages(threadId),
              builder: (context, snap) {
                if (snap.hasError) {
                  if (!_messagesStreamErrorLogged) {
                    _messagesStreamErrorLogged = true;
                    final err = snap.error!;
                    SchedulerBinding.instance.addPostFrameCallback((_) {
                      unawaited(
                        ExpansionAnalytics.log(
                          'direct_chat_messages_stream_error',
                          entityId: widget.userId,
                          sourceScreen: 'direct_chat',
                          extra: ExpansionAnalytics.errorExtras(err, code: 'watch_messages'),
                        ),
                      );
                    });
                  }
                  return ListView(
                    padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
                    children: [XrEmpty('${snap.error}')],
                  );
                }
                final list = snap.data ?? [];
                if (list.isEmpty && snap.connectionState == ConnectionState.waiting) {
                  return const XrLoading();
                }
                // Built oldest → newest, then shown in a reversed list so the
                // thread opens at the latest message, just above the composer.
                final items = <Widget>[];
                for (var i = 0; i < list.length; i++) {
                  final m = list[i];
                  if (_needsSeparator(i == 0 ? null : list[i - 1], m)) {
                    items.add(XrSysMsg(_sysTime(m.createdAt!)));
                  }
                  items.add(
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _messageItem(threadId, m, m.senderId == me),
                    ),
                  );
                }
                items.add(
                  const Padding(
                    padding: EdgeInsets.only(top: 14, bottom: 16),
                    child: Text(
                      'Press and hold a message to react or copy',
                      textAlign: TextAlign.center,
                      style: Xr.caption,
                    ),
                  ),
                );
                return ListView(
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(Xr.gutter, 8, Xr.gutter, 0),
                  children: items.reversed.toList(),
                );
              },
            ),
          ),
          if (showPending) _pendingAttachment(),
          XrComposer(
            children: [
              Expanded(
                child: XrComposerField(
                  controller: _controller,
                  hint: 'Message $firstName…',
                  onSubmitted: (_) => _send(),
                ),
              ),
              _SendButton(sending: _sending, onTap: _send),
            ],
          ),
        ],
      ),
    );
  }
}

/// Composer send — accent round `.icon-btn` with the `send` icon; a spinner
/// while the write is in flight.
class _SendButton extends StatelessWidget {
  const _SendButton({required this.sending, required this.onTap});

  final bool sending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (!sending) {
      return Semantics(
        label: 'Send',
        button: true,
        child: XrIconButton(icon: 'send', round: true, filled: Xr.accent, tooltip: 'Send', onTap: onTap),
      );
    }
    return Container(
      width: 40,
      height: 40,
      decoration: const BoxDecoration(color: Xr.accent, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
      ),
    );
  }
}
