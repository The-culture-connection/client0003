import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../services/dm_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../widgets/new_message_sheet.dart';
import '../widgets/user_profile_modal.dart';

String? _dmOtherParticipant(List<dynamic>? ids, String me) {
  if (ids == null || ids.length != 2) return null;
  final a = ids[0];
  final b = ids[1];
  if (a is! String || b is! String) return null;
  if (a == me) return b;
  if (b == me) return a;
  return null;
}

/// Same rule as the Mortarverse "conversation waiting" badge
/// (`MortarverseSignals.watchWaitingConversationPartners`): the other person
/// spoke last and there is activity newer than `last_read.<me>`.
bool _threadUnread(Map<String, dynamic>? data, String me) {
  if (data == null) return false;
  final last = data['last_sender_id'];
  if (last is! String || last.isEmpty || last == me) return false;
  final lastReadMap = data['last_read'];
  final lastRead = lastReadMap is Map ? lastReadMap[me] : null;
  if (lastRead is Timestamp) {
    final updatedAt = data['updated_at'];
    return updatedAt is Timestamp && updatedAt.compareTo(lastRead) > 0;
  }
  return true;
}

/// Inbox time stamp as the design writes it: `12m`, `1h`, `Mon`, `Dec 9`.
String _shortTime(DateTime? d) {
  if (d == null) return '';
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'now';
  if (diff.inHours < 1) return '${diff.inMinutes}m';
  if (diff.inDays < 1) return '${diff.inHours}h';
  if (diff.inDays < 7) {
    const w = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return w[d.weekday - 1];
  }
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[d.month - 1]} ${d.day}';
}

String _initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length >= 2) return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  return parts.first[0].toUpperCase();
}

/// Lists 1:1 threads from `dm_threads`.
///
/// Claude Design "Current app style" › AppMessages.dc.html (Inbox).
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('messages_inbox_started', sourceScreen: 'messages_inbox'));
    });
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final dm = DmRepository();
    final users = UserProfileRepository();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        // Matched-but-not-yet-talked people live here (beta ask:
                        // "where do I go to see the people I have matched with?").
                        _HeaderIcon(
                          icon: Icons.favorite_outline_rounded,
                          tooltip: 'Matches',
                          onPressed: () {
                            unawaited(
                              ExpansionAnalytics.log(
                                'messages_matches_opened',
                                sourceScreen: 'messages_inbox',
                              ),
                            );
                            context.push('/matches');
                          },
                        ),
                        // Start a conversation with anyone by name (beta ask:
                        // "there should be a way to start new messages").
                        _HeaderIcon(
                          icon: Icons.edit_outlined,
                          tooltip: 'New message',
                          onPressed: () => showNewMessageSheet(context),
                        ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(Ex.gutter, 6, Ex.gutter, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Inbox', style: Ex.screenTitle),
                        SizedBox(height: 8),
                        Text(
                          'Direct conversations. Message someone from their card anywhere in the app.',
                          style: Ex.lede,
                        ),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: Divider(height: 1, thickness: 1, color: Ex.rule),
                  ),
                ),
                if (me == null)
                  const SliverFillRemaining(
                    child: Center(child: Text('Sign in to see messages.', style: Ex.lede)),
                  )
                else
                  StreamBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
                    stream: dm.watchMyThreadDocs(),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        return SliverFillRemaining(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                '${snap.error}',
                                textAlign: TextAlign.center,
                                style: Ex.lede,
                              ),
                            ),
                          ),
                        );
                      }
                      final docs = snap.data ?? [];
                      if (docs.isEmpty && snap.connectionState == ConnectionState.waiting) {
                        return const SliverFillRemaining(
                          child: Center(child: CircularProgressIndicator(color: Ex.red)),
                        );
                      }
                      if (docs.isEmpty) {
                        return const SliverFillRemaining(
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'No conversations yet.',
                                textAlign: TextAlign.center,
                                style: Ex.lede,
                              ),
                            ),
                          ),
                        );
                      }
                      return SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: Ex.gutter),
                        sliver: SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final d = docs[index];
                              final data = d.data();
                              final ids = data?['participant_ids'] as List<dynamic>?;
                              final other = _dmOtherParticipant(ids, me);
                              final preview = data?['last_preview'] as String? ?? '';
                              if (other == null) return const SizedBox.shrink();
                              final updated = data?['updated_at'];
                              final fromMe = data?['last_sender_id'] == me;
                              return FutureBuilder<String>(
                                future: users.getDisplayNameForUser(other),
                                builder: (context, nameSnap) {
                                  final name = nameSnap.data ?? 'Member';
                                  return _InboxRow(
                                    name: name,
                                    preview: fromMe && preview.isNotEmpty ? 'You: $preview' : preview,
                                    // The uid initial is a stable fallback while
                                    // the display name is still resolving.
                                    initials: nameSnap.data != null
                                        ? _initialsOf(nameSnap.data!)
                                        : (other.isNotEmpty ? other[0].toUpperCase() : '?'),
                                    time: _shortTime(updated is Timestamp ? updated.toDate() : null),
                                    unread: _threadUnread(data, me),
                                    // The disc keeps its own target: the row opens
                                    // the thread, the avatar opens the person.
                                    onAvatarTap: () => showUserProfileModal(context, userId: other),
                                    onTap: () {
                                      unawaited(
                                        ExpansionAnalytics.log(
                                          'messages_thread_opened',
                                          entityId: other,
                                          sourceScreen: 'messages_inbox',
                                          attachmentType: 'dm',
                                        ),
                                      );
                                      context.push('/messages/direct/$other');
                                    },
                                  );
                                },
                              );
                            },
                            childCount: docs.length,
                          ),
                        ),
                      );
                    },
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 80)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 44×44 header icon (design: 20px glyph, 1.8 stroke, white).
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: Colors.white),
      ),
    );
  }
}

/// One inbox row: 48px pink disc, 14/700 name, 11px time, 13px preview,
/// 16px vertical padding over a `.12` hairline; gold dot when unread.
class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.name,
    required this.preview,
    required this.initials,
    required this.time,
    required this.unread,
    required this.onTap,
    required this.onAvatarTap,
  });

  final String name;
  final String preview;
  final String initials;
  final String time;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback onAvatarTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF))),
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: onAvatarTap,
              child: Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: Ex.pink, shape: BoxShape.circle),
                child: Text(
                  initials,
                  style: const TextStyle(
                    fontFamily: Cosmic.fontFamily,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: Cosmic.fontFamily,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (time.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Text(
                          time,
                          style: TextStyle(
                            fontFamily: Cosmic.fontFamily,
                            fontSize: 11,
                            fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
                            color: unread ? Ex.gold : Ex.faint,
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (preview.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: Cosmic.fontFamily,
                        fontSize: 13,
                        color: unread ? const Color(0xCCFFFFFF) : Ex.muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (unread) ...[
              const SizedBox(width: 12),
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(color: Ex.gold, shape: BoxShape.circle),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
