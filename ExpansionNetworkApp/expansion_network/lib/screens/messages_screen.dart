import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../profile/profile_utils.dart';
import '../services/dm_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/expansion_back.dart';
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

/// Inbox time stamp as the design writes it: `2m`, `1h`, `Mon`, `Dec 9`.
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

/// Lists 1:1 threads from `dm_threads`.
///
/// Expansion redesign mockup `VIEWS.inbox`, inside the Commons shell
/// (`/commons/messages`) — floating tab bar below, so the list keeps
/// [Xr.tabClearance] of bottom padding.
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final _dm = DmRepository();
  final _users = UserProfileRepository();

  /// One profile lookup per partner, not one per stream event.
  final Map<String, Future<({String name, String? photo})>> _people = {};

  Future<({String name, String? photo})> _person(String uid) {
    return _people.putIfAbsent(uid, () async {
      final d = await _users.getUserDoc(uid);
      if (d == null) return (name: 'Member', photo: null);
      return (name: profileDisplayName(d), photo: profileString(d['photo_url']));
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('messages_inbox_started', sourceScreen: 'messages_inbox'));
    });
  }

  Widget _header() {
    // `.back` row with an empty title; the mockup's trailing icon buttons.
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        children: [
          // Alerts land here with nothing underneath: back returns to the
          // Expansion app rather than the Mortarverse chooser.
          XrIconButton(icon: 'back', tooltip: 'Back', onTap: () => backToExpansion(context)),
          const Spacer(),
          // Matched-but-not-yet-talked people live here (beta ask:
          // "where do I go to see the people I have matched with?").
          XrIconButton(
            icon: 'heart',
            tooltip: 'Matches',
            onTap: () {
              unawaited(
                ExpansionAnalytics.log(
                  'messages_matches_opened',
                  sourceScreen: 'messages_inbox',
                ),
              );
              context.push('/matches');
            },
          ),
          const SizedBox(width: 8),
          // Start a conversation with anyone by name (beta ask:
          // "there should be a way to start new messages").
          XrIconButton(
            icon: 'edit',
            tooltip: 'New message',
            onTap: () => showNewMessageSheet(context),
          ),
        ],
      ),
    );
  }

  Widget _title({int? unread}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 6),
          child: Text('Messages', style: Xr.headline),
        ),
        if (unread != null && unread > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('$unread unread', style: Xr.captionPlain),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    const pad = EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, Xr.tabClearance);

    if (me == null) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: ListView(
          padding: pad,
          children: [_header(), _title(), const XrEmpty('Sign in to see messages.')],
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: StreamBuilder<List<DocumentSnapshot<Map<String, dynamic>>>>(
        stream: _dm.watchMyThreadDocs(),
        builder: (context, snap) {
          final docs = snap.data ?? [];
          final children = <Widget>[_header()];
          if (snap.hasError) {
            children
              ..add(_title())
              ..add(XrEmpty('${snap.error}'));
          } else if (docs.isEmpty && snap.connectionState == ConnectionState.waiting) {
            children
              ..add(_title())
              ..add(const XrLoading());
          } else if (docs.isEmpty) {
            children
              ..add(_title())
              ..add(const XrEmpty('No conversations yet. Message someone from their card anywhere in the app.'));
          } else {
            final rows = <Widget>[];
            var unreadCount = 0;
            for (final d in docs) {
              final data = d.data();
              final other = _dmOtherParticipant(data?['participant_ids'] as List<dynamic>?, me);
              if (other == null) continue;
              final unread = _threadUnread(data, me);
              if (unread) unreadCount++;
              final preview = data?['last_preview'] as String? ?? '';
              final fromMe = data?['last_sender_id'] == me;
              final updated = data?['updated_at'];
              rows.add(
                FutureBuilder<({String name, String? photo})>(
                  future: _person(other),
                  builder: (context, p) {
                    final name = p.data?.name ?? 'Member';
                    return _InboxRow(
                      uid: other,
                      name: name,
                      photoUrl: p.data?.photo,
                      preview: fromMe && preview.isNotEmpty ? 'You: $preview' : preview,
                      time: _shortTime(updated is Timestamp ? updated.toDate() : null),
                      unread: unread,
                      // The avatar keeps its own target: the row opens the
                      // thread, the avatar opens the person.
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
                ),
              );
            }
            children
              ..add(_title(unread: unreadCount))
              ..addAll(rows);
          }
          return ListView(padding: pad, children: children);
        },
      ),
    );
  }
}

/// One `.list-row` of the inbox: avatar, name + relative time caption, and
/// the last message — white/500 with a red ● when unread.
class _InboxRow extends StatelessWidget {
  const _InboxRow({
    required this.uid,
    required this.name,
    required this.photoUrl,
    required this.preview,
    required this.time,
    required this.unread,
    required this.onTap,
    required this.onAvatarTap,
  });

  final String uid;
  final String name;
  final String? photoUrl;
  final String preview;
  final String time;
  final bool unread;
  final VoidCallback onTap;
  final VoidCallback onAvatarTap;

  @override
  Widget build(BuildContext context) {
    return XrListRow(
      onTap: onTap,
      leading: GestureDetector(
        onTap: onAvatarTap,
        child: XrAvatar(photoUrl: photoUrl, name: name, seed: uid),
      ),
      title: name,
      titleWidget: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: name, style: Xr.listTitle),
            if (time.isNotEmpty) TextSpan(text: '   $time', style: Xr.captionPlain),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitleWidget: preview.trim().isEmpty
          ? null
          : Text.rich(
              TextSpan(
                children: [
                  if (unread) const TextSpan(text: '● ', style: TextStyle(color: Xr.alert)),
                  TextSpan(text: preview),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: unread ? Xr.listSub.copyWith(color: Colors.white, fontWeight: FontWeight.w500) : Xr.listSub,
            ),
    );
  }
}
