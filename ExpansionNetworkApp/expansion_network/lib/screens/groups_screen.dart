import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../data/group_categories.dart';
import '../models/group_thread_firestore.dart';
import '../services/group_thread_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';

/// Groups tab (`groups_mobile`): headline + Create, the "Explore groups"
/// panel (opens the search / category browser in place), then the groups
/// you belong to as a two-column grid.
///
/// Ported from the Expansion redesign mockup (`VIEWS.groups`,
/// `VIEWS.exploreGroups`).
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  final _repo = GroupThreadRepository();
  final _search = TextEditingController();
  late final Stream<List<FsGroup>> _groups = _repo.watchGroups();
  bool _groupsStreamErrorLogged = false;

  /// Category chip; null = All.
  String? _category;

  /// Groups with a join request in flight from the Explore list.
  final Set<String> _joining = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('groups_directory_started', sourceScreen: 'groups_directory'));
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<FsGroup> _filter(List<FsGroup> all, String q) {
    if (q.trim().isEmpty) return all;
    final s = q.trim().toLowerCase();
    return all.where((g) {
      return g.name.toLowerCase().contains(s) ||
          (g.category ?? '').toLowerCase().contains(s) ||
          (g.description ?? '').toLowerCase().contains(s);
    }).toList();
  }

  /// Most recently active first, then by thread count, then members.
  List<FsGroup> _byActivity(List<FsGroup> source) {
    final copy = List<FsGroup>.from(source);
    copy.sort((a, b) {
      final ta = a.lastActivityAt;
      final tb = b.lastActivityAt;
      if (ta != null && tb != null) {
        final c = tb.compareTo(ta);
        if (c != 0) return c;
      } else if (ta != null) {
        return -1;
      } else if (tb != null) {
        return 1;
      }
      final tr = (b.threadCount ?? 0).compareTo(a.threadCount ?? 0);
      if (tr != 0) return tr;
      return b.memberCount.compareTo(a.memberCount);
    });
    return copy;
  }

  Future<void> _onCreateCommunity() async {
    unawaited(
      ExpansionAnalytics.log('groups_create_community_clicked', sourceScreen: 'groups_directory'),
    );
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'groups_create_blocked_suspended')) {
      return;
    }
    if (mounted) context.push('/groups/create');
  }

  void _openGroup(FsGroup g) => context.push('/groups/${g.id}');

  /// Same `joinGroup` callable + analytics as the group page. Closed groups
  /// come back `pending` (admin review).
  Future<void> _join(FsGroup g) async {
    if (_joining.contains(g.id)) return;
    await ExpansionAnalytics.log('group_join_clicked', entityId: g.id, sourceScreen: 'groups_directory');
    setState(() => _joining.add(g.id));
    try {
      final r = await _repo.joinGroup(g.id);
      if (!r.success) {
        unawaited(
          ExpansionAnalytics.log(
            'group_join_failed',
            entityId: g.id,
            sourceScreen: 'groups_directory',
            extra: const <String, Object?>{'error_code': 'join_callable_not_success'},
          ),
        );
      } else {
        await ExpansionAnalytics.log(
          r.pending ? 'group_join_pending_review' : 'group_join_succeeded_instant',
          entityId: g.id,
          sourceScreen: 'groups_directory',
        );
        if (mounted) {
          showXrToast(context, r.pending ? 'Request sent — an admin will review.' : 'You joined ${g.name}.');
        }
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'group_join_failed',
          entityId: g.id,
          sourceScreen: 'groups_directory',
          extra: ExpansionAnalytics.errorExtras(e, code: 'join_group'),
        ),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _joining.remove(g.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
        backgroundColor: Colors.transparent,
        body: StreamBuilder<List<FsGroup>>(
          stream: _groups,
          builder: (context, snap) {
            Widget? state;
            if (snap.hasError) {
              if (!_groupsStreamErrorLogged) {
                _groupsStreamErrorLogged = true;
                final err = snap.error!;
                SchedulerBinding.instance.addPostFrameCallback((_) {
                  unawaited(
                    ExpansionAnalytics.log(
                      'groups_stream_error',
                      sourceScreen: 'groups_directory',
                      extra: ExpansionAnalytics.errorExtras(err, code: 'watch_groups'),
                    ),
                  );
                });
              }
              state = XrEmpty('Could not load groups.\n${snap.error}');
            }
            final all = snap.data ?? const <FsGroup>[];
            if (state == null && snap.connectionState == ConnectionState.waiting && all.isEmpty) {
              state = const XrLoading();
            }
            return _groupsView(all, uid, state);
          },
        ),
    );
  }

  // ---- VIEWS.groups + VIEWS.exploreGroups --------------------------------
  //
  // One tab: your groups up top, then the whole directory (search, category
  // chips, Join / Request) inline — every group is visible here, not only
  // the ones you belong to.

  Widget _groupsView(List<FsGroup> all, String? uid, Widget? state) {
    final filtering = _search.text.trim().isNotEmpty || _category != null;
    final yours = _byActivity(all.where((g) => g.isMember(uid)).toList());
    var list = _filter(all, _search.text);
    if (_category != null) list = list.where((g) => (g.category ?? '').trim() == _category).toList();
    list = _byActivity(list);

    Widget pad(Widget w) => Padding(padding: const EdgeInsets.symmetric(horizontal: Xr.gutter), child: w);

    return ListView(
      padding: const EdgeInsets.fromLTRB(0, Xr.viewTop, 0, Xr.tabClearance),
      children: [
        pad(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 16),
            child: Row(
              children: [
                const Expanded(child: Text('Groups', style: Xr.headline)),
                Tooltip(
                  message: 'Create community',
                  child: XrPill(
                    label: 'Create',
                    icon: 'plus',
                    kind: XrPillKind.ghost,
                    small: true,
                    onPressed: _onCreateCommunity,
                  ),
                ),
              ],
            ),
          ),
        ),
        pad(
          XrSearchField(
            controller: _search,
            hint: 'Search for a group',
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 12),
        XrHScroll(
          children: [
            XrTag('All', on: _category == null, onTap: () => setState(() => _category = null)),
            for (final c in kGroupCategories)
              XrTag(c, on: _category == c, onTap: () => setState(() => _category = c)),
          ],
        ),
        if (state != null)
          pad(state)
        else ...[
          if (!filtering && yours.isNotEmpty) ...[
            pad(XrSection('Your groups', hint: '${yours.length}')),
            pad(_Grid2(children: [for (final g in yours) _YourGroupTile(group: g, onTap: () => _openGroup(g))])),
          ],
          pad(XrSection(filtering ? 'Results' : 'All groups', hint: list.isEmpty ? null : '${list.length}')),
          if (list.isEmpty)
            pad(XrEmpty(all.isEmpty ? 'No communities yet. Start one.' : 'No communities match your search.'))
          else
            for (var i = 0; i < list.length; i++)
              pad(
                XrListRow(
                  last: i == list.length - 1,
                  onTap: () => _openGroup(list[i]),
                  leading: GroupArtTile(group: list[i], size: 64, radius: 18, iconSize: 26),
                  title: list[i].name,
                  subtitle: [
                    '${list[i].memberCount} ${list[i].memberCount == 1 ? 'member' : 'members'}',
                    if ((list[i].category ?? '').trim().isNotEmpty) list[i].category!.trim(),
                  ].join(' · '),
                  trailing: _joinPill(list[i], uid),
                ),
              ),
        ],
      ],
    );
  }

  /// Join / Joined / Requested — only states the `joinGroup` callable
  /// really produces. Private communities can't be self-joined, so they get
  /// no button (the group page explains it).
  Widget? _joinPill(FsGroup g, String? uid) {
    if (g.isMember(uid)) {
      return XrPill(label: 'Joined', kind: XrPillKind.ghost, small: true, onPressed: () => _openGroup(g));
    }
    if (g.isPending(uid)) {
      return const XrPill(label: 'Requested', kind: XrPillKind.ghost, small: true);
    }
    if (uid == null || g.isPrivateCommunity) return null;
    final busy = _joining.contains(g.id);
    return XrPill(
      label: g.status == 'Open' ? 'Join' : 'Request',
      small: true,
      busy: busy,
      onPressed: busy ? null : () => _join(g),
    );
  }
}

/// `.grid2` — two columns, 10px gaps, rows as tall as their tallest tile.
class _Grid2 extends StatelessWidget {
  const _Grid2({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + 2 < children.length ? 10 : 0),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: children[i]),
                const SizedBox(width: 10),
                Expanded(child: i + 1 < children.length ? children[i + 1] : const SizedBox.shrink()),
              ],
            ),
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// `.chip.center` tile in "Your groups": 74px round art with a red glow,
/// name, member count.
class _YourGroupTile extends StatelessWidget {
  const _YourGroupTile({required this.group, required this.onTap});
  final FsGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final n = group.memberCount;
    return XrChip(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Color(0x99E41A28), blurRadius: 30, spreadRadius: -6)],
            ),
            child: GroupArtTile(group: group, size: 74, radius: 37, iconSize: 30),
          ),
          const SizedBox(height: 12),
          Text(
            group.name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: Xr.font, fontSize: 13, height: 1.3, fontWeight: FontWeight.w600, color: Colors.white),
          ),
          const SizedBox(height: 4),
          Text('$n ${n == 1 ? 'member' : 'members'}', textAlign: TextAlign.center, style: Xr.captionPlain),
        ],
      ),
    );
  }
}

// =========================================================================
// Group art — shared with the group page.
// =========================================================================

/// The mockup's per-group gradients + icons, keyed off the group's real
/// category (falls back to a stable pick from the id).
abstract final class GroupArt {
  // GROUPS[*].g in the mockup: linear-gradient(140deg, a, b).
  static const _red = [Color(0xFFE41A28), Color(0xFF3A070B)];
  static const _amber = [Color(0xFFC98A2C), Color(0xFF5A1A06)];
  static const _plum = [Color(0xFFA8327E), Color(0xFF2A0A22)];
  static const _copper = [Color(0xFFB4532A), Color(0xFF2E0C05)];
  static const _gold = [Color(0xFFE6DBB4), Color(0xFF4A3C18)];
  static const _wine = [Color(0xFF8E1630), Color(0xFF22050C)];
  static const _all = [_red, _amber, _plum, _copper, _gold, _wine];

  static const Map<String, (List<Color>, String)> _byCategory = {
    'Business & Entrepreneurship': (_red, 'brief'),
    'Marketing & Brand Growth': (_plum, 'mega'),
    'Money, Funding & Resources': (_gold, 'coin'),
    'Operations & Logistics': (_copper, 'bolt'),
    'Community & Networking': (_wine, 'users'),
    'Events & Opportunities': (_amber, 'cal'),
    'Industry-Specific': (_plum, 'store'),
    'Wins, Lessons & Advice': (_red, 'star'),
  };

  static LinearGradient gradient(FsGroup g) {
    final hit = _byCategory[(g.category ?? '').trim()];
    if (hit != null) return Xr.linear(140, hit.$1);
    var h = 0;
    for (final c in g.id.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return Xr.linear(140, _all[h % _all.length]);
  }

  static String icon(FsGroup g) => _byCategory[(g.category ?? '').trim()]?.$2 ?? 'users';
}

/// Rounded group art: the group's photo when it has one, else its category
/// gradient with the category icon.
class GroupArtTile extends StatelessWidget {
  const GroupArtTile({
    super.key,
    required this.group,
    required this.size,
    required this.radius,
    required this.iconSize,
    this.border,
    this.forceIcon = false,
  });

  final FsGroup group;
  final double size;
  final double radius;
  final double iconSize;
  final BoxBorder? border;

  /// Always draw gradient + icon (e.g. the tile overlapping a photo cover).
  final bool forceIcon;

  @override
  Widget build(BuildContext context) {
    final url = forceIcon ? '' : (group.imageUrl ?? '').trim();
    final art = DecoratedBox(
      decoration: BoxDecoration(gradient: GroupArt.gradient(group)),
      child: Center(child: XrIcon(GroupArt.icon(group), size: iconSize, stroke: 1.5, color: Colors.white)),
    );
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius), border: border),
      child: url.isEmpty
          ? art
          : CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (_, _, _) => art),
    );
  }
}
