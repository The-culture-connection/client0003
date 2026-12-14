import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/group_thread_firestore.dart';
import '../profile/profile_utils.dart';
import '../services/group_thread_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';
import '../utils/staff_claims.dart';
import '../widgets/group_thread/firestore_thread_tile.dart';
import '../widgets/user_profile_modal.dart';
import 'groups_screen.dart' show GroupArt, GroupArtTile;

/// Community hub (`groups_mobile`): each item in the list is a **thread** (like a Reddit post).
///
/// Ported from the Expansion redesign mockup (`VIEWS.group`): cover + icon
/// tile, title, access line, member avatars, membership actions, then
/// Threads / Members / About tabs.
class GroupDetailScreen extends StatefulWidget {
  const GroupDetailScreen({required this.groupId, super.key});

  final String groupId;

  @override
  State<GroupDetailScreen> createState() => _GroupDetailScreenState();
}

enum _GroupTab { feed, members, about }

class _GroupDetailScreenState extends State<GroupDetailScreen> {
  final _repo = GroupThreadRepository();
  final _users = UserProfileRepository();
  final _scroll = ScrollController();
  late final Stream<FsGroup?> _group = _repo.watchGroup(widget.groupId);

  _GroupTab _tab = _GroupTab.feed;
  GroupThreadSort _sort = GroupThreadSort.newest;
  final List<FsGroupThread> _threads = [];
  QueryDocumentSnapshot<Map<String, dynamic>>? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  final _newTitle = TextEditingController();
  final _newBody = TextEditingController();
  bool _busyJoin = false;
  bool _groupDetailNotFoundLogged = false;
  bool _groupWatchStreamErrorLogged = false;

  /// `users/{uid}` lookups for member names / photos, one per uid.
  final Map<String, Future<Map<String, dynamic>?>> _memberDocs = {};

  Future<Map<String, dynamic>?> _memberDoc(String uid) =>
      _memberDocs.putIfAbsent(uid, () => _users.getUserDoc(uid).catchError((Object _) => null));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log(
          'group_detail_started',
          entityId: widget.groupId,
          sourceScreen: 'group_detail',
        ),
      );
    });
    _scroll.addListener(_onScroll);
    _loadFirstPage();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _newTitle.dispose();
    _newBody.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_tab != _GroupTab.feed) return;
    if (!_hasMore || _loadingMore || _loading) return;
    final pos = _scroll.position;
    if (pos.pixels > pos.maxScrollExtent - 320) {
      _loadMore();
    }
  }

  Future<void> _loadFirstPage() async {
    setState(() {
      _loading = true;
      _threads.clear();
      _cursor = null;
      _hasMore = true;
    });
    try {
      final page = await _repo.fetchThreadsPage(
        groupId: widget.groupId,
        sort: _sort,
        limit: 15,
      );
      if (!mounted) return;
      setState(() {
        _threads.addAll(page.threads);
        _cursor = page.lastDoc;
        _hasMore = page.threads.length >= 15;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _loadMore() async {
    if (!_hasMore || _cursor == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.fetchThreadsPage(
        groupId: widget.groupId,
        sort: _sort,
        limit: 15,
        cursor: _cursor,
      );
      if (!mounted) return;
      setState(() {
        _threads.addAll(page.threads);
        _cursor = page.lastDoc;
        _hasMore = page.threads.length >= 15;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _onSort(GroupThreadSort s) async {
    if (_sort == s) return;
    setState(() => _sort = s);
    await _loadFirstPage();
  }

  Future<void> _join(FsGroup g) async {
    if (_busyJoin) return;
    await ExpansionAnalytics.log(
      'group_join_clicked',
      entityId: widget.groupId,
      sourceScreen: 'group_detail',
    );
    setState(() => _busyJoin = true);
    try {
      final r = await _repo.joinGroup(widget.groupId);
      if (!mounted) return;
      if (!r.success) {
        unawaited(
          ExpansionAnalytics.log(
            'group_join_failed',
            entityId: widget.groupId,
            sourceScreen: 'group_detail',
            extra: const <String, Object?>{'error_code': 'join_callable_not_success'},
          ),
        );
      }
      if (r.success) {
        if (r.pending) {
          await ExpansionAnalytics.log(
            'group_join_pending_review',
            entityId: widget.groupId,
            sourceScreen: 'group_detail',
          );
        } else {
          await ExpansionAnalytics.log(
            'group_join_succeeded_instant',
            entityId: widget.groupId,
            sourceScreen: 'group_detail',
          );
        }
        if (!mounted) return;
        showXrToast(context, r.pending ? 'Request sent — an admin will review.' : 'You joined ${g.name}.');
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'group_join_failed',
          entityId: widget.groupId,
          sourceScreen: 'group_detail',
          extra: ExpansionAnalytics.errorExtras(e, code: 'join_group'),
        ),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busyJoin = false);
    }
  }

  Future<void> _leave(FsGroup g) async {
    final ok = await showXrSheet<bool>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Leave group?', style: Xr.h2),
          const SizedBox(height: 8),
          Text('You will stop seeing posts in ${g.name}.', style: Xr.bodyText),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: XrPill(label: 'Cancel', kind: XrPillKind.ghost, block: true, onPressed: () => Navigator.pop(ctx, false)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: XrPill(label: 'Leave', block: true, onPressed: () => Navigator.pop(ctx, true)),
              ),
            ],
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repo.leaveGroup(widget.groupId);
      unawaited(
        ExpansionAnalytics.log(
          'group_leave_confirmed',
          entityId: widget.groupId,
          sourceScreen: 'group_detail',
        ),
      );
      if (mounted) {
        showXrToast(context, 'You left the group.');
        context.pop();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  /// Returns true when the thread was created.
  Future<bool> _submitPost() async {
    final body = _newBody.text.trim();
    if (body.isEmpty) return false;
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'group_create_thread_blocked_suspended')) {
      return false;
    }
    try {
      final threadId = await _repo.createThread(
        groupId: widget.groupId,
        title: _newTitle.text.trim().isEmpty ? null : _newTitle.text.trim(),
        body: body,
      );
      await ExpansionAnalytics.log(
        'group_thread_created',
        entityId: threadId,
        sourceScreen: 'group_detail',
        extra: <String, Object?>{'group_id': widget.groupId},
      );
      if (!mounted) return true;
      _newTitle.clear();
      _newBody.clear();
      unawaited(_loadFirstPage());
      return true;
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'group_create_failed',
          entityId: widget.groupId,
          sourceScreen: 'group_detail',
          extra: ExpansionAnalytics.errorExtras(e, code: 'create_thread'),
        ),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      return false;
    }
  }

  Future<void> _openCreatePost(String groupName) async {
    unawaited(
      ExpansionAnalytics.log(
        'group_create_thread_opened',
        entityId: widget.groupId,
        sourceScreen: 'group_detail',
      ),
    );
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'group_create_thread_blocked_suspended')) {
      return;
    }
    if (!mounted) return;
    var publishing = false;
    await showXrSheet<void>(
      context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('New thread', style: Xr.h2)),
                  XrIconButton(icon: 'x', tooltip: 'Close', onTap: () => Navigator.pop(ctx)),
                ],
              ),
              const SizedBox(height: 6),
              XrEyebrow('Posting to $groupName'),
              const XrLabel('Title'),
              XrInput(controller: _newTitle, hint: 'Title (optional)'),
              const XrLabel('Post *'),
              XrTextArea(
                controller: _newBody,
                hint: 'What do you want to share?',
                minLines: 4,
                maxLines: 8,
                onChanged: (_) => setSheet(() {}),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: XrPill(label: 'Cancel', kind: XrPillKind.ghost, block: true, onPressed: () => Navigator.pop(ctx)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: XrPill(
                      label: 'Publish',
                      block: true,
                      busy: publishing,
                      onPressed: _newBody.text.trim().isEmpty
                          ? null
                          : () async {
                              setSheet(() => publishing = true);
                              final ok = await _submitPost();
                              if (!ctx.mounted) return;
                              setSheet(() => publishing = false);
                              if (ok) Navigator.pop(ctx);
                            },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return StreamBuilder<FsGroup?>(
      stream: _group,
      builder: (context, snap) {
        if (snap.hasError) {
          if (!_groupWatchStreamErrorLogged) {
            _groupWatchStreamErrorLogged = true;
            final err = snap.error!;
            SchedulerBinding.instance.addPostFrameCallback((_) {
              unawaited(
                ExpansionAnalytics.log(
                  'groups_stream_error',
                  entityId: widget.groupId,
                  sourceScreen: 'group_detail',
                  extra: ExpansionAnalytics.errorExtras(err, code: 'watch_group'),
                ),
              );
            });
          }
          return _plainPage(XrEmpty('Could not load group.\n${snap.error}'));
        }
        final g = snap.data;
        if (snap.connectionState == ConnectionState.waiting && g == null) {
          return _plainPage(const XrLoading());
        }
        if (g == null) {
          if (!_groupDetailNotFoundLogged) {
            _groupDetailNotFoundLogged = true;
            unawaited(
              ExpansionAnalytics.log(
                'group_detail_not_found',
                entityId: widget.groupId,
                sourceScreen: 'group_detail',
              ),
            );
          }
          return _plainPage(const XrEmpty('Group not found or you cannot view it.'));
        }

        final joined = g.isMember(uid);
        final pending = g.isPending(uid);

        return FutureBuilder<bool>(
          key: ValueKey<String>('manage-${g.id}-$uid-${g.createdBy}'),
          future: canManageMobileGroup(uid: uid, createdBy: g.createdBy),
          builder: (context, manageSnap) {
            final canManage = manageSnap.data == true;
            final bottom = 40 + MediaQuery.paddingOf(context).bottom;
            return Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                children: [
                  const Positioned.fill(child: XrField()),
                  CustomScrollView(
                    controller: _scroll,
                    slivers: [
                      SliverToBoxAdapter(child: _header(g, joined, pending, canManage, uid)),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, bottom),
                        sliver: switch (_tab) {
                          _GroupTab.feed => _feedTab(g, joined, pending),
                          _GroupTab.members => _membersTab(g),
                          _GroupTab.about => _aboutTab(g, joined),
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Error / loading / not-found states: field + back bar.
  Widget _plainPage(Widget body) {
    return XrPage(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
        children: [
          XrBackBar(title: 'Group', onBack: _back),
          body,
        ],
      ),
    );
  }

  // Deep links land here with no stack — fall back to Groups.
  void _back() => context.canPop() ? context.pop() : context.go('/groups');

  /// `VIEWS.group` header: 170px cover, 78px icon tile overlapping it,
  /// `.h2` title, access caption, avatars + member count, action pills, tabs.
  Widget _header(FsGroup g, bool joined, bool pending, bool canManage, String? uid) {
    final top = MediaQuery.paddingOf(context).top;
    final category = (g.category ?? '').trim();
    final (String accessIcon, String access) = g.isPrivateCommunity
        ? ('lock', 'Private group')
        : g.status == 'Open'
            ? ('globe', 'Open group')
            : ('lock', 'Members-only group');
    final n = g.memberCount;
    final threads = g.threadCount;
    final countLine = [
      '$n ${n == 1 ? 'member' : 'members'}',
      if (threads != null) '$threads ${threads == 1 ? 'thread' : 'threads'}',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                XrCover(imageUrl: g.imageUrl, background: GroupArt.gradient(g), height: 124),
                // The 78px tile overlaps the cover by 40 (`margin-top:-40px`).
                const SizedBox(height: 38),
              ],
            ),
            Positioned(
              left: Xr.gutter,
              bottom: 0,
              child: GroupArtTile(
                group: g,
                size: 78,
                radius: 22,
                iconSize: 32,
                forceIcon: true,
                border: Border.all(color: Colors.black, width: 3),
              ),
            ),
            Positioned(
              top: top + 8,
              left: Xr.gutter,
              child: XrIconButton(icon: 'back', tooltip: 'Back to groups', onTap: _back),
            ),
            if (canManage)
              Positioned(
                top: top + 8,
                right: Xr.gutter,
                child: XrIconButton(
                  icon: 'edit',
                  tooltip: 'Edit community',
                  onTap: () => context.push('/groups/${widget.groupId}/edit'),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
          child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 12),
                    Text(g.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: Xr.h2),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        XrIcon(accessIcon, size: 11, color: Xr.faint),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            category.isEmpty ? access : '$access · $category',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Xr.captionPlain,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        _MemberAvatars(ids: g.memberIds.take(3).toList(), lookup: _memberDoc),
                        if (g.memberIds.isNotEmpty) const SizedBox(width: 10),
                        Expanded(child: Text(countLine, style: Xr.bodyText)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _actions(g, joined, pending, uid),
                    XrTabs(
                      labels: const ['Threads', 'Members', 'About'],
                      index: _tab.index,
                      onSelect: (i) => setState(() => _tab = _GroupTab.values[i]),
                    ),
                  ],
          ),
        ),
      ],
    );
  }

  /// The mockup's two-pill row, carrying the group's real actions:
  /// New thread + Joined (→ leave) for members, Join / Request to join for
  /// others, and disabled states for pending requests and private groups.
  Widget _actions(FsGroup g, bool joined, bool pending, String? uid) {
    if (joined) {
      return Row(
        children: [
          Expanded(
            child: XrPill(label: 'New thread', icon: 'plus', block: true, onPressed: () => _openCreatePost(g.name)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: XrPill(label: 'Joined', icon: 'check', kind: XrPillKind.ghost, block: true, onPressed: () => _leave(g)),
          ),
        ],
      );
    }
    if (pending) {
      return const XrPill(label: 'Request pending', kind: XrPillKind.ghost, block: true);
    }
    if (g.isPrivateCommunity) {
      return const XrPill(label: 'Private', icon: 'lock', kind: XrPillKind.ghost, block: true);
    }
    return XrPill(
      label: g.status == 'Open' ? 'Join group' : 'Request to join',
      block: true,
      busy: _busyJoin,
      onPressed: _busyJoin || uid == null ? null : () => _join(g),
    );
  }

  Widget _feedTab(FsGroup g, bool joined, bool pending) {
    if (pending) {
      return const SliverToBoxAdapter(child: XrEmpty('Your request to join is pending admin approval.'));
    }
    if (!joined) {
      if (g.isPrivateCommunity) {
        return const SliverToBoxAdapter(
          child: XrPanel(
            child: Column(
              children: [
                XrEyebrow('Private community', center: true),
                SizedBox(height: 10),
                Text(
                  'You cannot join on your own. A staff member must add you to this community.',
                  textAlign: TextAlign.center,
                  style: Xr.bodyText,
                ),
              ],
            ),
          ),
        );
      }
      return SliverToBoxAdapter(
        child: XrPanel(
          child: Column(
            children: [
              const Text('Join this group', textAlign: TextAlign.center, style: Xr.strongSmall),
              const SizedBox(height: 8),
              Text(
                g.status == 'Open'
                    ? 'Join to see posts and participate in discussions.'
                    : 'This group is closed. You can request to join.',
                textAlign: TextAlign.center,
                style: Xr.bodyText,
              ),
              const SizedBox(height: 16),
              XrPill(
                label: g.status == 'Open' ? 'Join group' : 'Request to join',
                busy: _busyJoin,
                onPressed: _busyJoin ? null : () => _join(g),
              ),
            ],
          ),
        ),
      );
    }

    return SliverList(
      delegate: SliverChildListDelegate([
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: XrTags(
            children: [
              XrTag('New', on: _sort == GroupThreadSort.newest, onTap: () => _onSort(GroupThreadSort.newest)),
              XrTag('Top', on: _sort == GroupThreadSort.top, onTap: () => _onSort(GroupThreadSort.top)),
              XrTag('Helpful', on: _sort == GroupThreadSort.helpful, onTap: () => _onSort(GroupThreadSort.helpful)),
            ],
          ),
        ),
        if (_loading)
          const XrLoading()
        else if (_threads.isEmpty)
          const XrEmpty('No threads yet. Tap New thread to start one.')
        else ...[
          for (final t in _threads)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: FirestoreThreadTile(groupId: widget.groupId, thread: t, repo: _repo),
            ),
          if (_loadingMore) const XrLoading(padding: EdgeInsets.all(16)),
        ],
      ]),
    );
  }

  Widget _membersTab(FsGroup g) {
    final ids = g.memberIds;
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (ids.isEmpty) {
      return const SliverToBoxAdapter(child: XrEmpty('No members yet.'));
    }
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, i) {
          final memberUid = ids[i];
          final isMe = memberUid == me;
          return FutureBuilder<Map<String, dynamic>?>(
            future: _memberDoc(memberUid),
            builder: (context, snap) {
              final d = snap.data;
              final name = d == null ? 'Member' : profileDisplayName(d);
              return XrListRow(
                last: i == ids.length - 1,
                onTap: () => showUserProfileModal(context, userId: memberUid),
                leading: XrAvatar(
                  photoUrl: d == null ? null : profileString(d['photo_url']),
                  name: name,
                  seed: memberUid,
                  size: XrAvatarSize.sm,
                ),
                title: isMe ? '$name (you)' : name,
                trailing: isMe
                    ? null
                    : XrPill(
                        label: 'Message',
                        icon: 'msg',
                        kind: XrPillKind.ghost,
                        small: true,
                        onPressed: () {
                          unawaited(
                            ExpansionAnalytics.log(
                              'group_member_message_clicked',
                              entityId: memberUid,
                              sourceScreen: 'group_detail',
                              attachmentType: 'dm',
                            ),
                          );
                          context.push('/messages/direct/$memberUid');
                        },
                      ),
              );
            },
          );
        },
        childCount: ids.length,
      ),
    );
  }

  Widget _aboutTab(FsGroup g, bool joined) {
    final desc = g.description ?? 'No description yet.';
    final rules = g.rulesText ??
        'Be respectful, stay on topic, and support fellow members. Staff may remove content that violates community standards.';
    final category = (g.category ?? '').trim();
    return SliverList(
      delegate: SliverChildListDelegate([
        XrPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const XrEyebrow('About'),
              const SizedBox(height: 10),
              Text(desc, style: Xr.bodyText),
              const XrHair(margin: EdgeInsets.only(top: 14, bottom: 4)),
              XrKeyValue(k: 'Category', v: category.isEmpty ? '—' : category),
              XrKeyValue(k: 'Status', v: g.status),
            ],
          ),
        ),
        const SizedBox(height: 12),
        XrPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const XrEyebrow('Group rules'),
              const SizedBox(height: 10),
              Text(rules, style: Xr.bodyText),
            ],
          ),
        ),
        if (joined) ...[
          const SizedBox(height: 18),
          XrPill(label: 'Leave group', kind: XrPillKind.outline, block: true, onPressed: () => _leave(g)),
        ],
      ]),
    );
  }
}

/// `.avs` of the first few members, from their real `users/{uid}` docs.
class _MemberAvatars extends StatefulWidget {
  const _MemberAvatars({required this.ids, required this.lookup});

  final List<String> ids;
  final Future<Map<String, dynamic>?> Function(String uid) lookup;

  @override
  State<_MemberAvatars> createState() => _MemberAvatarsState();
}

class _MemberAvatarsState extends State<_MemberAvatars> {
  late Future<List<Map<String, dynamic>?>> _docs = _fetch();

  Future<List<Map<String, dynamic>?>> _fetch() => Future.wait(widget.ids.map(widget.lookup));

  @override
  void didUpdateWidget(covariant _MemberAvatars old) {
    super.didUpdateWidget(old);
    if (old.ids.join(',') != widget.ids.join(',')) _docs = _fetch();
  }

  @override
  Widget build(BuildContext context) {
    final ids = widget.ids;
    if (ids.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<List<Map<String, dynamic>?>>(
      future: _docs,
      builder: (context, snap) {
        final docs = snap.data?.length == ids.length ? snap.data : null;
        return XrAvatarStack(
          avatars: [
            for (var i = 0; i < ids.length; i++)
              (
                docs?[i] == null ? null : profileString(docs![i]!['photo_url']),
                docs?[i] == null ? 'Member' : profileDisplayName(docs![i]!),
                ids[i],
              ),
          ],
        );
      },
    );
  }
}
