import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/group_thread_firestore.dart';
import '../services/group_thread_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';
import '../utils/staff_claims.dart';
import '../widgets/group_thread/firestore_thread_tile.dart';
import '../widgets/user_profile_modal.dart';

/// Community hub (`groups_mobile`): each item in the list is a **thread** (like a Reddit post).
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

  _GroupTab _tab = _GroupTab.feed;
  GroupThreadSort _sort = GroupThreadSort.newest;
  final List<FsGroupThread> _threads = [];
  QueryDocumentSnapshot<Map<String, dynamic>>? _cursor;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _showCreatePost = false;
  final _newTitle = TextEditingController();
  final _newBody = TextEditingController();
  bool _busyJoin = false;
  bool _communityAboutExpanded = false;
  bool _groupDetailNotFoundLogged = false;
  bool _groupWatchStreamErrorLogged = false;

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
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            r.pending ? 'Request sent — an admin will review.' : 'You joined ${g.name}.',
          ),
        ),
      );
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
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave group?'),
        content: Text('You will stop seeing posts in ${g.name}.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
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
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('You left the group.')));
        context.pop();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _submitPost() async {
    final body = _newBody.text.trim();
    if (body.isEmpty) return;
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'group_create_thread_blocked_suspended')) {
      return;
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
      if (!mounted) return;
      setState(() {
        _showCreatePost = false;
        _newTitle.clear();
        _newBody.clear();
      });
      await _loadFirstPage();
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
    }
  }


  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return StreamBuilder<FsGroup?>(
      stream: _repo.watchGroup(widget.groupId),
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
          return Scaffold(
            backgroundColor: Colors.transparent,
            appBar: _plainAppBar(),
            body: _centeredMessage('Could not load group.\n${snap.error}'),
          );
        }
        final g = snap.data;
        if (snap.connectionState == ConnectionState.waiting && g == null) {
          return const Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(child: CircularProgressIndicator(color: Ex.red)),
          );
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
          return Scaffold(
            backgroundColor: Colors.transparent,
            appBar: _plainAppBar(),
            body: _centeredMessage('Group not found or you cannot view it.'),
          );
        }

        final joined = g.isMember(uid);
        final pending = g.isPending(uid);

        return FutureBuilder<bool>(
          key: ValueKey<String>('manage-${g.id}-$uid-${g.createdBy}'),
          future: canManageMobileGroup(uid: uid, createdBy: g.createdBy),
          builder: (context, manageSnap) {
            final canManage = manageSnap.data == true;
            final bottomInset = MediaQuery.paddingOf(context).bottom;
            return Scaffold(
              backgroundColor: Colors.transparent,
              body: Stack(
                children: [
                  const ExRedPlanet(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(g, joined, pending, canManage),
                      Expanded(
                        child: MediaQuery.removePadding(
                          context: context,
                          removeTop: true,
                          child: switch (_tab) {
                            _GroupTab.feed => _feedTab(g, joined, pending),
                            _GroupTab.members => _membersTab(g),
                            _GroupTab.about => _aboutTab(g, joined),
                          },
                        ),
                      ),
                    ],
                  ),
                  if (_showCreatePost) _createPostSheet(g.name),
                  if (joined && _tab == _GroupTab.feed && !_showCreatePost)
                    Positioned(
                      right: Ex.gutter,
                      bottom: 24 + bottomInset,
                      child: FloatingActionButton(
                        tooltip: 'New thread',
                        onPressed: () async {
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
                          if (mounted) setState(() => _showCreatePost = true);
                        },
                        backgroundColor: Ex.red,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const CircleBorder(),
                        child: const Icon(Icons.add),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  PreferredSizeWidget _plainAppBar() {
    return AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: Colors.white,
      elevation: 0,
      title: const Text('Group', style: TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 16, fontWeight: FontWeight.w600)),
    );
  }

  Widget _centeredMessage(String text) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Ex.gutter),
        child: Text(text, textAlign: TextAlign.center, style: Ex.meta),
      ),
    );
  }

  /// AppGroupDetail header: 200px cover (incl. status bar) with round black
  /// back button, 23/600 title, meta + join pill row, underline tabs.
  Widget _header(FsGroup g, bool joined, bool pending, bool canManage) {
    final top = MediaQuery.paddingOf(context).top;
    final url = g.imageUrl;
    final threads = g.threadCount;
    final meta = [
      '${g.memberCount} members',
      threads != null ? '$threads threads' : 'Threads',
      g.status == 'Open' ? 'Open' : 'Closed',
      if (g.isPrivateCommunity) 'Private',
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 156 + top,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (url != null && url.isNotEmpty)
                Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const ColoredBox(color: Ex.slot),
                )
              else
                const ColoredBox(color: Ex.slot),
              Positioned(
                top: top + 8,
                left: 12,
                child: _CircleIconButton(
                  icon: Icons.chevron_left_rounded,
                  tooltip: 'Back to groups',
                  // Deep links land here with no stack — fall back to Groups.
                  onTap: () => context.canPop() ? context.pop() : context.go('/groups'),
                ),
              ),
              if (canManage)
                Positioned(
                  top: top + 8,
                  right: 12,
                  child: _CircleIconButton(
                    icon: Icons.edit_outlined,
                    iconSize: 18,
                    tooltip: 'Edit community',
                    onTap: () => context.push('/groups/${widget.groupId}/edit'),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Ex.gutter, 18, Ex.gutter, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                g.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: Cosmic.fontFamily,
                  fontSize: 23,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.23,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: Ex.meta),
                  ),
                  const SizedBox(width: 12),
                  _membershipPill(g, joined, pending),
                ],
              ),
            ],
          ),
        ),
        ExUnderlineTabs(
          labels: const ['Threads', 'Members', 'About'],
          index: _tab.index,
          padding: const EdgeInsets.fromLTRB(Ex.gutter, 14, Ex.gutter, 0),
          onSelect: (i) => setState(() => _tab = _GroupTab.values[i]),
        ),
      ],
    );
  }

  /// The design's "Joined" / "Join group" toggle, wired to the screen's
  /// existing join request and leave-confirmation flows.
  Widget _membershipPill(FsGroup g, bool joined, bool pending) {
    if (joined) {
      return _SmallPill(label: 'Joined', onTap: () => _leave(g));
    }
    if (pending) {
      return const _SmallPill(label: 'Requested', onTap: null);
    }
    if (g.isPrivateCommunity) {
      return const _SmallPill(label: 'Private', onTap: null);
    }
    return _SmallPill(
      label: 'Join group',
      filled: true,
      busy: _busyJoin,
      onTap: _busyJoin ? null : () => _join(g),
    );
  }

  /// Group metadata (not a thread). Shown above thread cards on the Threads tab.
  Widget _communityMetadataCard(FsGroup g) {
    final about = (g.description ?? '').trim();
    final aboutLines = _communityAboutExpanded ? null : 4;
    final category = (g.category ?? '').trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(Ex.gutter, 16, Ex.gutter, 0),
      child: ExGlassCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExEyebrow(category.isNotEmpty ? 'Community · $category' : 'Community'),
            const SizedBox(height: 8),
            if (about.isNotEmpty) ...[
              Text(
                about,
                maxLines: aboutLines,
                overflow: aboutLines != null ? TextOverflow.ellipsis : null,
                style: const TextStyle(
                  fontFamily: Cosmic.fontFamily,
                  fontSize: 13,
                  height: 1.4,
                  color: Colors.white,
                ),
              ),
              if (about.length > 140 || about.split('\n').length > 3)
                ExTextLink(
                  label: _communityAboutExpanded ? 'Show less' : 'Show full about',
                  center: false,
                  onTap: () => setState(() => _communityAboutExpanded = !_communityAboutExpanded),
                ),
            ] else
              const Text('No about text yet.', style: Ex.meta),
          ],
        ),
      ),
    );
  }

  Widget _feedTab(FsGroup g, bool joined, bool pending) {
    if (pending) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(Ex.gutter, 24, Ex.gutter, 24),
        children: const [
          Text(
            'Your request to join is pending admin approval.',
            textAlign: TextAlign.center,
            style: Ex.lede,
          ),
        ],
      );
    }
    if (!joined) {
      if (g.isPrivateCommunity) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(Ex.gutter, 16, Ex.gutter, 24),
          children: const [
            ExGlassCard(
              padding: EdgeInsets.all(20),
              child: Column(
                children: [
                  ExEyebrow('Private community'),
                  SizedBox(height: 10),
                  Text(
                    'You cannot join on your own. A staff member must add you to this community.',
                    textAlign: TextAlign.center,
                    style: Ex.lede,
                  ),
                ],
              ),
            ),
          ],
        );
      }
      return ListView(
        padding: const EdgeInsets.fromLTRB(Ex.gutter, 16, Ex.gutter, 24),
        children: [
          ExGlassCard(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                const Text('Join this group', style: Ex.cardTitle, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  g.status == 'Open'
                      ? 'Join to see posts and participate in discussions.'
                      : 'This group is closed. You can request to join.',
                  textAlign: TextAlign.center,
                  style: Ex.lede,
                ),
                const SizedBox(height: 16),
                ExPill(
                  label: 'Join Group',
                  height: 40,
                  busy: _busyJoin,
                  onPressed: _busyJoin ? null : () => _join(g),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(child: _communityMetadataCard(g)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Ex.gutter, 22, Ex.gutter, 12),
            child: Row(
              children: [
                const Expanded(child: ExEyebrow('Threads', color: Ex.muted)),
                _SmallPill(
                  label: 'New',
                  height: 30,
                  selected: _sort == GroupThreadSort.newest,
                  onTap: () => _onSort(GroupThreadSort.newest),
                ),
                const SizedBox(width: 6),
                _SmallPill(
                  label: 'Top',
                  height: 30,
                  selected: _sort == GroupThreadSort.top,
                  onTap: () => _onSort(GroupThreadSort.top),
                ),
                const SizedBox(width: 6),
                _SmallPill(
                  label: 'Helpful',
                  height: 30,
                  selected: _sort == GroupThreadSort.helpful,
                  onTap: () => _onSort(GroupThreadSort.helpful),
                ),
              ],
            ),
          ),
        ),
        if (_loading)
          const SliverFillRemaining(
            child: Center(child: CircularProgressIndicator(color: Ex.red)),
          )
        else if (_threads.isEmpty)
          const SliverFillRemaining(
            child: Center(
              child: Text('No threads yet. Tap + to start one.', style: Ex.meta),
            ),
          )
        else
          // FirestoreThreadTile pads itself 16px sideways; +4 = the 20px gutter.
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  if (i >= _threads.length) {
                    return _loadingMore
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Center(child: CircularProgressIndicator(color: Ex.red)),
                          )
                        : const SizedBox.shrink();
                  }
                  final t = _threads[i];
                  return FirestoreThreadTile(
                    groupId: widget.groupId,
                    thread: t,
                    repo: _repo,
                  );
                },
                childCount: _threads.length + (_loadingMore ? 1 : 0),
              ),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: 100 + MediaQuery.paddingOf(context).bottom)),
      ],
    );
  }

  Widget _membersTab(FsGroup g) {
    final ids = g.memberIds;
    final me = FirebaseAuth.instance.currentUser?.uid;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(Ex.gutter, 16, Ex.gutter, 30 + MediaQuery.paddingOf(context).bottom),
      itemCount: ids.isEmpty ? 1 : ids.length + 1,
      itemBuilder: (context, i) {
        if (ids.isEmpty) {
          return const Text('No members yet.', style: Ex.meta);
        }
        if (i == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ExEyebrow('Members (${ids.length})', color: Ex.muted),
          );
        }
        final memberUid = ids[i - 1];
        return InkWell(
          onTap: () => showUserProfileModal(context, userId: memberUid),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _rowRule)),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: Ex.red, shape: BoxShape.circle),
                  child: Text(
                    memberUid.length >= 2 ? memberUid.substring(0, 2).toUpperCase() : '?',
                    style: const TextStyle(
                      fontFamily: Cosmic.fontFamily,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FutureBuilder<String>(
                    future: _users.getDisplayNameForUser(memberUid),
                    builder: (context, snap) {
                      final name = snap.data ?? 'Member';
                      return Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ex.cardTitle);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                _SmallPill(
                  label: 'Message',
                  onTap: memberUid == me
                      ? null
                      : () {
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
                const SizedBox(width: 4),
                const Icon(Icons.chevron_right, color: Ex.muted, size: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _aboutTab(FsGroup g, bool joined) {
    final desc = g.description ?? 'No description yet.';
    final rules = g.rulesText ??
        'Be respectful, stay on topic, and support fellow members. Staff may remove content that violates community standards.';
    return ListView(
      padding: EdgeInsets.fromLTRB(Ex.gutter, 16, Ex.gutter, 30 + MediaQuery.paddingOf(context).bottom),
      children: [
        ExGlassCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ExEyebrow('About'),
              const SizedBox(height: 10),
              Text(desc, style: _bodyText),
              const SizedBox(height: 12),
              _kv('Category', g.category ?? '—'),
              _kv('Status', g.status),
            ],
          ),
        ),
        const SizedBox(height: 18),
        ExGlassCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ExEyebrow('Group rules'),
              const SizedBox(height: 10),
              Text(rules, style: _bodyText),
            ],
          ),
        ),
        if (joined) ...[
          const SizedBox(height: 18),
          ExPill(
            label: 'Leave Group',
            kind: ExPillKind.outline,
            onPressed: () => _leave(g),
          ),
        ],
      ],
    );
  }

  static const TextStyle _bodyText = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 13,
    height: 1.5,
    color: Ex.muted,
  );

  Widget _kv(String k, String v) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 88, child: Text(k, style: Ex.meta)),
          Expanded(
            child: Text(
              v,
              style: const TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 13, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _createPostSheet(String groupName) {
    return Positioned.fill(
      child: GestureDetector(
        onTap: () => setState(() => _showCreatePost = false),
        child: Container(
          color: Colors.black54,
          alignment: Alignment.bottomCenter,
          child: GestureDetector(
            onTap: () {},
            child: Material(
              color: const Color(0xF2000000),
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(Ex.radius)),
                side: BorderSide(color: Ex.rule),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Ex.gutter, 12, Ex.gutter, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'New thread',
                              style: TextStyle(
                                fontFamily: Cosmic.fontFamily,
                                fontSize: 23,
                                height: 1.15,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.23,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close',
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => setState(() => _showCreatePost = false),
                          ),
                        ],
                      ),
                      ExEyebrow('Posting to $groupName', color: Ex.muted),
                      const SizedBox(height: 18),
                      _UnderlineInput(
                        controller: _newTitle,
                        label: 'Title',
                        hint: 'Title (optional)',
                      ),
                      const SizedBox(height: 18),
                      _UnderlineInput(
                        controller: _newBody,
                        label: 'Post',
                        hint: 'What do you want to share?',
                        maxLines: 6,
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          Expanded(
                            child: ExPill(
                              label: 'Cancel',
                              kind: ExPillKind.outline,
                              onPressed: () => setState(() => _showCreatePost = false),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ExPill(
                              label: 'Publish',
                              onPressed: _newBody.text.trim().isEmpty ? null : _submitPost,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// `rgba(255,255,255,.12)` — list-row divider.
const Color _rowRule = Color(0x1FFFFFFF);

/// 40px black circle over the cover (back / edit).
class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.iconSize = 24,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: iconSize, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// The design's 36px inline pill (12/500, .08em, uppercase, 0 14px):
/// outlined `#4a4a4a` by default, white-filled when [filled] or [selected].
class _SmallPill extends StatelessWidget {
  const _SmallPill({
    required this.label,
    required this.onTap,
    this.filled = false,
    this.selected = false,
    this.busy = false,
    this.height = 36,
  });

  final String label;
  final VoidCallback? onTap;
  final bool filled;
  final bool selected;
  final bool busy;
  final double height;

  @override
  Widget build(BuildContext context) {
    final solid = filled || selected;
    final fg = solid ? Colors.black : Colors.white;
    return Opacity(
      opacity: onTap == null && !busy && !selected ? 0.45 : 1,
      child: SizedBox(
        height: height,
        child: Material(
          color: solid ? Colors.white : Colors.transparent,
          shape: StadiumBorder(
            side: BorderSide(color: solid ? Colors.white : const Color(0xFF4A4A4A)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: height < 36 ? 10 : 14),
              child: Center(
                widthFactor: 1,
                child: busy
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                      )
                    : Text(label.toUpperCase(), style: Ex.pill.copyWith(color: fg)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Label-over-underline input (ExUnderlineField's look) that also takes
/// `maxLines` and a live `onChanged`, which the post sheet needs.
class _UnderlineInput extends StatelessWidget {
  const _UnderlineInput({
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLines = 1,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLines;
  final ValueChanged<String>? onChanged;

  static const _line = UnderlineInputBorder(
    borderSide: BorderSide(color: Ex.hairline, width: 1.5),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label.toUpperCase(), style: Ex.eyebrow.copyWith(color: Ex.muted)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          minLines: 1,
          onChanged: onChanged,
          cursorColor: Ex.gold,
          style: const TextStyle(
            fontFamily: Cosmic.fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w500,
            color: Colors.white,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: Color(0x59FFFFFF),
            ),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            border: _line,
            enabledBorder: _line,
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.white, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}
