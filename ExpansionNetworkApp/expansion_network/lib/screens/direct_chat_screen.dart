import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/dm_message.dart';
import '../services/dm_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../widgets/messaging_attachment_preview.dart';
import '../widgets/user_profile_modal.dart';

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

  final _controller = TextEditingController();
  final _dm = DmRepository();
  final _users = UserProfileRepository();
  String? _pendingAttachType;
  String? _pendingAttachId;
  bool _sending = false;
  bool _messagesStreamErrorLogged = false;
  /// Firestore-backed display name for initials when Auth has no display name / photo.
  String? _cachedMeDisplayHint;
  /// Partner's display name for incoming message avatars ([_PersonDisc] initials).
  String? _cachedPartnerDisplayHint;

  @override
  void initState() {
    super.initState();
    _pendingAttachType = widget.initialAttachmentType;
    _pendingAttachId = widget.initialAttachmentId;
    // Opening the thread counts as reading it — clears the Mortarverse
    // "conversation waiting" badge for this thread.
    unawaited(_dm.markThreadRead(partnerUid: widget.userId));
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      unawaited(
        _users.getDisplayNameForUser(uid).then((name) {
          if (!mounted) return;
          final t = name.trim();
          if (t.isNotEmpty && t != 'Member') {
            setState(() => _cachedMeDisplayHint = t);
          }
        }),
      );
    }
    unawaited(
      _users.getDisplayNameForUser(widget.userId).then((name) {
        if (!mounted) return;
        final t = name.trim();
        setState(() => _cachedPartnerDisplayHint = t.isNotEmpty ? t : 'Member');
      }),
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

  /// Text used to derive initials on [_PersonDisc] when the signed-in user has no photo.
  String _displayHintForSignedInUser() {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return 'Member';
    final dn = u.displayName?.trim();
    if (dn != null && dn.isNotEmpty) return dn;
    final em = u.email?.trim();
    if (em != null && em.isNotEmpty) {
      final local = em.split('@').first.trim();
      if (local.isNotEmpty) return local;
    }
    return 'Member';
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

  void _showReactionPicker(String threadId, DmMessage m, String me) {
    final current = m.reactions[me];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(Ex.radius)),
        side: BorderSide(color: Ex.rule),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 22),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final emoji in _reactionEmojis)
                InkResponse(
                  radius: 32,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(_toggleReaction(threadId, m, emoji));
                  },
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: emoji == current ? Ex.red.withValues(alpha: 0.25) : Colors.transparent,
                      border: Border.all(
                        color: emoji == current ? Ex.red : Colors.transparent,
                      ),
                    ),
                    child: Text(emoji, style: const TextStyle(fontSize: 28)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Small chips under a bubble: one per distinct emoji with its count. Your
  /// own reaction is outlined — tap it to remove (tapping another emoji's chip
  /// switches your reaction to it).
  Widget _reactionChips(String threadId, DmMessage m, String me, {required bool mine}) {
    final counts = <String, int>{};
    for (final emoji in m.reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    final myEmoji = m.reactions[me];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        alignment: mine ? WrapAlignment.end : WrapAlignment.start,
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final entry in counts.entries)
            GestureDetector(
              onTap: () => unawaited(_toggleReaction(threadId, m, entry.key)),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Ex.slot,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: entry.key == myEmoji ? Ex.red : Ex.hairline,
                  ),
                ),
                child: Text(
                  entry.value > 1 ? '${entry.key} ${entry.value}' : entry.key,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Bubble time stamp in the design's short form (`12m`, `1h`, `Mon`, `Dec 9`).
  static String _shortTime(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${diff.inHours}h';
    if (diff.inDays < 7) {
      const w = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return w[d.weekday - 1];
    }
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${mo[d.month - 1]} ${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: Text('Sign in to chat.', style: Ex.lede)),
      );
    }
    final threadId = dmThreadIdForUsers(me, widget.userId);

    // Claude Design "Current app style" › AppDirectChat.dc.html.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            children: [
              // Header: back chevron, 36px disc, 15/700 name + 11px meta,
              // over a 1px `.2` rule.
              Container(
                decoration: const BoxDecoration(
                  border: Border(bottom: BorderSide(color: Ex.rule)),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 14, 12),
                    child: Row(
                      children: [
                        ExBackButton(
                          // A push notification or match flow can land here with no
                          // stack to pop ("stuck in the direct messenger") — fall
                          // back to the messages inbox.
                          onTap: () => context.canPop()
                              ? context.pop()
                              : context.go('/commons/messages'),
                        ),
                        const SizedBox(width: 6),
                        FutureBuilder<String>(
                          future: _users.getDisplayNameForUser(widget.userId),
                          builder: (context, snap) {
                            final name = snap.data ?? 'Member';
                            return Expanded(
                              child: Row(
                                children: [
                                  _PersonDisc(
                                    userId: widget.userId,
                                    size: 36,
                                    displayNameHint: name,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontFamily: Cosmic.fontFamily,
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const Text(
                                          'Direct message',
                                          style: TextStyle(
                                            fontFamily: Cosmic.fontFamily,
                                            fontSize: 11,
                                            color: Ex.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_pendingAttachType != null &&
                  _pendingAttachId != null &&
                  ['job', 'skill', 'event'].contains(_pendingAttachType))
                Container(
                  decoration: const BoxDecoration(
                    color: Ex.slot,
                    border: Border(bottom: BorderSide(color: Ex.rule)),
                  ),
                  padding: const EdgeInsets.fromLTRB(Ex.gutter, 8, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'This message will include the card below.',
                              style: Ex.meta,
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: Ex.gold),
                            onPressed: () => setState(() {
                              _pendingAttachType = null;
                              _pendingAttachId = null;
                            }),
                            child: const Text(
                              'Remove',
                              style: TextStyle(
                                fontFamily: Cosmic.fontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      MessagingAttachmentPreview(
                        attachmentType: _pendingAttachType!,
                        attachmentId: _pendingAttachId!,
                        compact: true,
                      ),
                    ],
                  ),
                ),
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
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text('${snap.error}', textAlign: TextAlign.center, style: Ex.lede),
                        ),
                      );
                    }
                    final list = snap.data ?? [];
                    if (list.isEmpty && snap.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator(color: Ex.red));
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: Ex.gutter, vertical: 16),
                      itemCount: list.length,
                      itemBuilder: (context, index) {
                        final m = list[index];
                        final mine = m.senderId == me;
                        // Time under the last bubble of a run from one sender.
                        final endsRun = index == list.length - 1 ||
                            list[index + 1].senderId != m.senderId;
                        final stamp = endsRun && m.createdAt != null ? _shortTime(m.createdAt!) : null;
                        final maxBubble = MediaQuery.sizeOf(context).width * 0.78;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (!mine) ...[
                                _PersonDisc(
                                  userId: widget.userId,
                                  size: 28,
                                  displayNameHint: _cachedPartnerDisplayHint ?? 'Member',
                                ),
                                const SizedBox(width: 8),
                              ],
                              Flexible(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: maxBubble),
                                  child: Column(
                                    crossAxisAlignment:
                                        mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                                    children: [
                                      if (m.attachmentType != null &&
                                          m.attachmentId != null &&
                                          ['job', 'skill', 'event'].contains(m.attachmentType))
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 8),
                                          child: MessagingAttachmentPreview(
                                            attachmentType: m.attachmentType!,
                                            attachmentId: m.attachmentId!,
                                            compact: true,
                                          ),
                                        ),
                                      GestureDetector(
                                        onLongPress: () => _showReactionPicker(threadId, m, me),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                          decoration: BoxDecoration(
                                            color: mine ? Ex.red : Ex.slot,
                                            // Design: 999px. 20px is a full pill on one
                                            // line and stays legible when text wraps.
                                            borderRadius: BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            m.text,
                                            style: TextStyle(
                                              fontFamily: Cosmic.fontFamily,
                                              fontSize: 14,
                                              height: 1.45,
                                              fontWeight: mine ? FontWeight.w500 : FontWeight.w400,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (m.reactions.isNotEmpty)
                                        _reactionChips(threadId, m, me, mine: mine),
                                      if (stamp != null)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: Text(
                                            stamp,
                                            style: const TextStyle(
                                              fontFamily: Cosmic.fontFamily,
                                              fontSize: 10,
                                              color: Ex.faint,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (mine) ...[
                                const SizedBox(width: 8),
                                _PersonDisc(
                                  userId: me,
                                  size: 28,
                                  displayNameHint: _cachedMeDisplayHint ?? _displayHintForSignedInUser(),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              // Composer: 50px pill, `.26` hairline, 38px red send disc.
              SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Ex.gutter, 0, Ex.gutter, 8),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    padding: const EdgeInsets.fromLTRB(14, 0, 6, 0),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(25),
                      border: Border.all(color: Ex.hairline),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            cursorColor: Ex.gold,
                            style: const TextStyle(
                              fontFamily: Cosmic.fontFamily,
                              fontSize: 14,
                              color: Colors.white,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Type a message…',
                              hintStyle: const TextStyle(
                                fontFamily: Cosmic.fontFamily,
                                fontSize: 14,
                                color: Ex.faint,
                              ),
                              filled: false,
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(vertical: 14),
                            ),
                            minLines: 1,
                            maxLines: 4,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 38,
                          height: 38,
                          child: Material(
                            color: Ex.red,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _sending ? null : _send,
                              child: Center(
                                child: _sending
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                      )
                                    : const Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 18,
                                        color: Colors.white,
                                        semanticLabel: 'Send',
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The design's initials disc (pink, black 13/600 initials). Tapping opens the
/// person's profile modal, as the avatar here always has.
class _PersonDisc extends StatelessWidget {
  const _PersonDisc({required this.userId, required this.size, this.displayNameHint});

  final String userId;
  final double size;
  final String? displayNameHint;

  static String _initials(String? name) {
    if (name == null || name.trim().isEmpty) return '?';
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return parts.first.length >= 2
        ? parts.first.substring(0, 2).toUpperCase()
        : parts.first[0].toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Ex.pink,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: userId.isEmpty ? null : () => showUserProfileModal(context, userId: userId),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: Text(
              _initials(displayNameHint),
              style: TextStyle(
                fontFamily: Cosmic.fontFamily,
                fontSize: size >= 36 ? 13 : 11,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
