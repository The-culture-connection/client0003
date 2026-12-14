import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/group_thread_firestore.dart';
import '../services/group_thread_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';

/// Groups discovery: subreddit-style communities in `groups_mobile`, then threads inside each group.
/// Layout: **Your groups** → **Featured communities** → **Explore** (everyone else).
///
/// Styled after Claude Design "Current app style" › AppGroups.dc.html.
class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  final _repo = GroupThreadRepository();
  final _search = TextEditingController();
  bool _groupsStreamErrorLogged = false;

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

  /// Featured strip = top two communities by recent activity (not `isFeatured` flags).
  List<FsGroup> _topTwoByActivity(List<FsGroup> source) {
    if (source.isEmpty) return [];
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
    return copy.take(2).toList();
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

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Title row — `padding:62px 20px 0` in the 390×844 artboard; the
              // shell's SafeArea already clears the status bar, so 18 here.
              Padding(
                padding: const EdgeInsets.fromLTRB(Ex.gutter, 18, Ex.gutter, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Expanded(child: Text('Groups', style: Ex.screenTitle)),
                    _OutlineChipButton(
                      label: 'Start a group',
                      tooltip: 'Create community',
                      onTap: _onCreateCommunity,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: StreamBuilder<List<FsGroup>>(
                  stream: _repo.watchGroups(),
                  builder: (context, snap) {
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
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Ex.gutter),
                          child: Text(
                            'Could not load groups.\n${snap.error}',
                            textAlign: TextAlign.center,
                            style: Ex.meta,
                          ),
                        ),
                      );
                    }
                    final all = snap.data ?? [];
                    final filtered = _filter(all, _search.text);
                    final yours = filtered.where((g) => g.isMember(uid)).toList();
                    final featured = _topTwoByActivity(filtered);
                    // Explore: groups you have not joined (all other discoverable communities).
                    final explore = filtered.where((g) => !g.isMember(uid)).toList();

                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(Ex.gutter, 22, Ex.gutter, 0),
                          sliver: SliverToBoxAdapter(
                            child: _SearchField(
                              controller: _search,
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                        ),
                        if (snap.connectionState == ConnectionState.waiting && all.isEmpty)
                          const SliverFillRemaining(
                            child: Center(child: CircularProgressIndicator(color: Ex.red)),
                          )
                        else ...[
                          // --- Your groups ---
                          const SliverToBoxAdapter(
                            child: _SectionLabel('Your groups', top: 26),
                          ),
                          if (yours.isEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(Ex.gutter, 12, Ex.gutter, 0),
                                child: Text(
                                  uid == null
                                      ? 'Sign in to join communities.'
                                      : 'You have not joined any yet. Explore below or start one.',
                                  style: Ex.meta,
                                ),
                              ),
                            )
                          else
                            SliverToBoxAdapter(
                              child: _TileCarousel(groups: yours, uid: uid),
                            ),

                          // --- Featured communities ---
                          if (featured.isNotEmpty) ...[
                            const SliverToBoxAdapter(
                              child: _SectionLabel('Featured communities', top: 30),
                            ),
                            SliverToBoxAdapter(
                              child: _TileCarousel(groups: featured, uid: uid),
                            ),
                          ],

                          // --- Explore ---
                          const SliverToBoxAdapter(
                            child: _SectionLabel('Explore', top: 30),
                          ),
                          if (explore.isEmpty)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(Ex.gutter, 12, Ex.gutter, 0),
                                child: Text(
                                  filtered.isEmpty
                                      ? 'No communities match your search.'
                                      : 'You’re in every community here.',
                                  style: Ex.meta,
                                ),
                              ),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(Ex.gutter, 4, Ex.gutter, 0),
                              sliver: SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (context, i) => _ExploreRow(group: explore[i], index: i),
                                  childCount: explore.length,
                                ),
                              ),
                            ),
                        ],
                        const SliverToBoxAdapter(child: SizedBox(height: 30)),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// `rgba(255,255,255,.85)` — section labels.
const Color _labelColor = Color(0xD9FFFFFF);

/// `rgba(255,255,255,.12)` — list-row divider.
const Color _rowRule = Color(0x1FFFFFFF);

/// `rgba(255,255,255,.4)` — picture-slot placeholder text.
const Color _slotText = Color(0x66FFFFFF);

/// 11/600, .24em, uppercase, `.85` white.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {required this.top});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Ex.gutter, top, Ex.gutter, 0),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 2.64,
          color: _labelColor,
        ),
      ),
    );
  }
}

/// The 36px outlined "Start a group" pill (12/500, .08em, uppercase).
class _OutlineChipButton extends StatelessWidget {
  const _OutlineChipButton({required this.label, required this.onTap, this.tooltip});

  final String label;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final pill = SizedBox(
      height: 36,
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(side: BorderSide(color: Colors.white)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              widthFactor: 1,
              child: Text(label.toUpperCase(), style: Ex.pill.copyWith(color: Colors.white)),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? pill : Tooltip(message: tooltip!, child: pill);
  }
}

/// Underline search field in the board's field vocabulary (16/500 text,
/// 1.5px `.26` underline), with a live `onChanged` for filtering.
class _SearchField extends StatelessWidget {
  const _SearchField({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  static const _line = UnderlineInputBorder(
    borderSide: BorderSide(color: Ex.hairline, width: 1.5),
  );

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      cursorColor: Ex.gold,
      textInputAction: TextInputAction.search,
      style: const TextStyle(
        fontFamily: Cosmic.fontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w500,
        color: Colors.white,
      ),
      decoration: const InputDecoration(
        hintText: 'Search groups…',
        hintStyle: TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: Color(0x59FFFFFF),
        ),
        prefixIcon: Icon(Icons.search, size: 20, color: Ex.muted),
        prefixIconConstraints: BoxConstraints(minWidth: 30, minHeight: 20),
        filled: false,
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: 12),
        border: _line,
        enabledBorder: _line,
        focusedBorder: UnderlineInputBorder(
          borderSide: BorderSide(color: Colors.white, width: 1.5),
        ),
      ),
    );
  }
}

/// Group photo (or the empty `.06` slot with the group's initial).
class _GroupPhoto extends StatelessWidget {
  const _GroupPhoto({required this.group, required this.size, this.fill});

  final FsGroup group;
  final double size;

  /// Solid placeholder colour (Explore rows); defaults to the `.06` slot.
  final Color? fill;

  @override
  Widget build(BuildContext context) {
    final url = group.imageUrl;
    final initial = Text(
      group.name.isNotEmpty ? group.name[0].toUpperCase() : '?',
      style: TextStyle(
        fontFamily: Cosmic.fontFamily,
        fontSize: size >= 100 ? 28 : 18,
        fontWeight: FontWeight.w600,
        color: fill == null ? _slotText : Colors.black,
      ),
    );
    final placeholder = Container(
      width: size,
      height: size,
      color: fill ?? Ex.slot,
      alignment: Alignment.center,
      child: initial,
    );
    return ClipRRect(
      borderRadius: Ex.cardRadius,
      child: SizedBox(
        width: size,
        height: size,
        child: url == null || url.isEmpty
            ? placeholder
            : Image.network(
                url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => placeholder,
              ),
      ),
    );
  }
}

/// Horizontal strip of 150px group tiles (AppGroups "Your groups").
class _TileCarousel extends StatelessWidget {
  const _TileCarousel({required this.groups, required this.uid});

  final List<FsGroup> groups;
  final String? uid;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 12 + 150 + 8 + 34 + 3 + 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Ex.gutter, 12, Ex.gutter, 0),
        itemCount: groups.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (context, i) => _GroupTile(group: groups[i], uid: uid),
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group, required this.uid});

  final FsGroup group;
  final String? uid;

  @override
  Widget build(BuildContext context) {
    final joined = group.isMember(uid);
    final threads = group.threadCount;
    final snippet = (group.lastActivitySnippet ?? '').trim();
    final category = (group.category ?? '').trim();
    final counts = '${group.memberCount} members · ${threads != null ? '$threads threads' : 'Threads'}';
    final privateNote = !joined && group.isPrivateCommunity ? ' · Private' : '';
    return InkWell(
      onTap: () => context.push('/groups/${group.id}'),
      borderRadius: Ex.cardRadius,
      child: SizedBox(
        width: 150,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _GroupPhoto(group: group, size: 150),
            const SizedBox(height: 8),
            Text(
              group.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Ex.cardTitle.copyWith(height: 1.2),
            ),
            const SizedBox(height: 3),
            if (group.looksActiveRecently)
              const ExEyebrow('Active')
            else if (category.isNotEmpty)
              Text(
                category.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Ex.eyebrow,
              ),
            Text(
              snippet.isNotEmpty ? snippet : '$counts$privateNote',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Ex.meta.copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Suggested for you" row: 52px tile, name + meta, 36px pill.
class _ExploreRow extends StatelessWidget {
  const _ExploreRow({required this.group, required this.index});

  final FsGroup group;
  final int index;

  @override
  Widget build(BuildContext context) {
    final threads = group.threadCount;
    final category = (group.category ?? '').trim();
    final snippet = (group.lastActivitySnippet ?? '').trim();
    final meta = [
      '${group.memberCount} members',
      threads != null ? '$threads threads' : 'Threads',
      if (category.isNotEmpty) category,
    ].join(' · ');
    void open() => context.push('/groups/${group.id}');
    return InkWell(
      onTap: open,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _rowRule)),
        ),
        child: Row(
          children: [
            _GroupPhoto(
              group: group,
              size: 52,
              fill: index.isEven ? Ex.teal : Ex.pink,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Ex.cardTitle,
                  ),
                  const SizedBox(height: 2),
                  Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ex.meta),
                  if (snippet.isNotEmpty)
                    Text(snippet, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ex.meta),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // Same affordance the featured card's "Join" / "Private" label had:
            // opens the group, where the join request lives.
            if (group.isPrivateCommunity)
              _RowPill(label: 'Private', onTap: open, filled: false)
            else
              _RowPill(label: 'View', onTap: open, filled: true),
          ],
        ),
      ),
    );
  }
}

class _RowPill extends StatelessWidget {
  const _RowPill({required this.label, required this.onTap, required this.filled});

  final String label;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: Material(
        color: filled ? Ex.red : Colors.transparent,
        shape: StadiumBorder(
          side: filled ? BorderSide.none : const BorderSide(color: Color(0xFF4A4A4A)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: 1,
              child: Text(
                label.toUpperCase(),
                style: Ex.pill.copyWith(color: filled ? Colors.white : Ex.muted),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
