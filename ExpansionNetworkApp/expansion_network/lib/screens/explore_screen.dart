import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/explore_job.dart';
import '../models/explore_skill_listing.dart';
import '../models/network_member_hit.dart';
import '../services/explore_listings_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/app_theme.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';
import '../utils/relative_time.dart';
import '../widgets/expansion_compose_fab.dart';
import '../widgets/poster_profile_avatar.dart';
import '../widgets/user_profile_modal.dart';

/// Discover jobs (Firestore), skills (Firestore), and **Network Search** (`users` by name).
///
/// Active filter is read from [GoRouterState] (`/explore?filter=jobs|skills|network`) so deep links
/// from Home and chip taps stay in sync with [StatefulShellRoute] branch state.
///
/// Claude Design "Current app style" › AppExplore.dc.html.
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

enum _ExploreFilter { all, jobs, skills, networkSearch }

const _filterLabels = <_ExploreFilter, String>{
  _ExploreFilter.all: 'All',
  _ExploreFilter.jobs: 'Jobs',
  _ExploreFilter.skills: 'Skills',
  _ExploreFilter.networkSearch: 'Network Search',
};

class _ExploreScreenState extends State<ExploreScreen> {
  final _repo = ExploreListingsRepository();
  final _profileRepo = UserProfileRepository();
  final _networkSearchController = TextEditingController();
  Timer? _networkDebounce;
  Timer? _searchQueryAnalyticsDebounce;
  String _networkQuery = '';
  List<NetworkMemberHit> _networkHits = [];
  bool _networkLoading = false;
  bool _exploreStreamErrorLogged = false;
  String? _lastNoResultsKey;
  int _lastNoResultsAtMs = 0;

  static _ExploreFilter _filterFromParam(String? raw) {
    final p = raw?.toLowerCase().trim() ?? '';
    switch (p) {
      case 'jobs':
      case 'job':
        return _ExploreFilter.jobs;
      case 'skills':
      case 'skill':
        return _ExploreFilter.skills;
      case 'network':
      case 'networksearch':
        return _ExploreFilter.networkSearch;
      default:
        return _ExploreFilter.all;
    }
  }

  _ExploreFilter _filterFor(BuildContext context) {
    final raw = GoRouterState.of(context).uri.queryParameters['filter'];
    return _filterFromParam(raw);
  }

  @override
  void dispose() {
    _networkDebounce?.cancel();
    _searchQueryAnalyticsDebounce?.cancel();
    _networkSearchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('explore_screen_started', sourceScreen: 'explore'));
    });
  }

  void _onNetworkSearchChanged(String value) {
    _networkDebounce?.cancel();
    _networkDebounce = Timer(const Duration(milliseconds: 400), () => _runNetworkSearch(value));

    _searchQueryAnalyticsDebounce?.cancel();
    _searchQueryAnalyticsDebounce = Timer(const Duration(milliseconds: 550), () {
      final q = value.trim();
      if (q.length < 2) return;
      unawaited(
        ExpansionAnalytics.log(
          'explore_network_search_query_updated',
          sourceScreen: 'explore',
          extra: <String, Object?>{'query_len': q.length},
        ),
      );
    });
  }

  void _maybeLogNetworkSearchNoResults(String q) {
    if (q.length < 2) return;
    final key = q.toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_lastNoResultsKey == key && now - _lastNoResultsAtMs < 90000) return;
    _lastNoResultsKey = key;
    _lastNoResultsAtMs = now;
    unawaited(
      ExpansionAnalytics.log(
        'explore_network_search_no_results',
        sourceScreen: 'explore',
        extra: <String, Object?>{'query_len': q.length},
      ),
    );
  }

  Future<void> _runNetworkSearch(String raw) async {
    final q = raw.trim();
    if (!mounted) return;
    setState(() {
      _networkQuery = q;
      if (q.length < 2) {
        _networkHits = [];
        _networkLoading = false;
      }
    });
    if (q.length < 2) return;

    setState(() => _networkLoading = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final hits = await _profileRepo.searchMembersByName(q, excludeUid: uid);
      if (!mounted) return;
      setState(() {
        _networkHits = hits;
        _networkLoading = false;
      });
      if (hits.isEmpty && q.length >= 2) {
        _maybeLogNetworkSearchNoResults(q);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _networkHits = [];
        _networkLoading = false;
      });
    }
  }

  /// Same analytics + navigation the old filter chips ran.
  void _selectFilter(BuildContext context, _ExploreFilter from, _ExploreFilter to) {
    if (from != to) {
      unawaited(
        ExpansionAnalytics.log(
          'explore_filter_changed',
          sourceScreen: 'explore',
          extra: <String, Object?>{'from': from.name, 'to': to.name},
        ),
      );
    }
    switch (to) {
      case _ExploreFilter.all:
        context.go('/explore');
      case _ExploreFilter.jobs:
        context.go('/explore?filter=jobs');
      case _ExploreFilter.skills:
        context.go('/explore?filter=skills');
      case _ExploreFilter.networkSearch:
        context.go('/explore?filter=network');
        if (_networkSearchController.text.trim().length >= 2) {
          _runNetworkSearch(_networkSearchController.text);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final filter = _filterFor(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: ExpansionComposeFab(
        heroTag: 'compose-explore',
        onPressed: () => _openPostMenu(context),
      ),
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: StreamBuilder<List<ExploreJob>>(
              stream: _repo.watchJobs(),
              builder: (context, jobSnap) {
                return StreamBuilder<List<ExploreSkillListing>>(
                  stream: _repo.watchSkillListings(),
                  builder: (context, skillSnap) {
                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Text('Explore', style: Ex.screenTitle),
                                if (filter == _ExploreFilter.networkSearch) ...[
                                  const SizedBox(height: 16),
                                  _SearchPill(
                                    controller: _networkSearchController,
                                    onChanged: _onNetworkSearchChanged,
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    'Matches first and last names on member profiles (case-insensitive after you type).',
                                    style: Ex.meta,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                          sliver: SliverToBoxAdapter(
                            child: _tileGrid(context, filter, jobSnap),
                          ),
                        ),
                        const SliverToBoxAdapter(child: SizedBox(height: 8)),
                        SliverToBoxAdapter(
                          child: ExUnderlineTabs(
                            labels: [for (final f in _ExploreFilter.values) _filterLabels[f]!],
                            index: filter.index,
                            onSelect: (i) => _selectFilter(context, filter, _ExploreFilter.values[i]),
                          ),
                        ),
                        _listing(context, filter, uid, jobSnap, skillSnap),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _tileGrid(
    BuildContext context,
    _ExploreFilter filter,
    AsyncSnapshot<List<ExploreJob>> jobSnap,
  ) {
    final jobCount = jobSnap.data?.length;
    final jobsMeta = jobCount == null
        ? 'Open roles'
        : '$jobCount open ${jobCount == 1 ? 'role' : 'roles'}';
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _ExploreTile(
                color: Ex.pink,
                meta: 'Run matching',
                title: 'Matches',
                onTap: () => context.push('/matching'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ExploreTile(
                color: Ex.pink,
                meta: jobsMeta,
                title: 'Jobs',
                onTap: () => _selectFilter(context, filter, _ExploreFilter.jobs),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _ExploreTile(
                color: Ex.teal,
                meta: 'Trade what you know',
                title: 'Skills',
                onTap: () => _selectFilter(context, filter, _ExploreFilter.skills),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ExploreTile(
                color: Ex.gold,
                meta: 'Network search',
                title: 'People',
                onTap: () => _selectFilter(context, filter, _ExploreFilter.networkSearch),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _listing(
    BuildContext context,
    _ExploreFilter filter,
    String? uid,
    AsyncSnapshot<List<ExploreJob>> jobSnap,
    AsyncSnapshot<List<ExploreSkillListing>> skillSnap,
  ) {
    final bottom = ExTabBar.clearance(context) + 20;
    if (jobSnap.hasError || skillSnap.hasError) {
      if (!_exploreStreamErrorLogged) {
        _exploreStreamErrorLogged = true;
        final err = jobSnap.error ?? skillSnap.error;
        if (err != null) {
          unawaited(
            ExpansionAnalytics.log(
              'explore_stream_error',
              sourceScreen: 'explore',
              extra: ExpansionAnalytics.errorExtras(err, code: 'explore_jobs_skills_streams'),
            ),
          );
        }
      }
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, bottom),
        sliver: SliverToBoxAdapter(
          child: ExGlassCard(
            child: Text('${jobSnap.error ?? skillSnap.error}', style: Ex.meta),
          ),
        ),
      );
    }
    final jobs = jobSnap.data ?? [];
    final skills = skillSnap.data ?? [];
    final showJobs = filter == _ExploreFilter.all || filter == _ExploreFilter.jobs;
    final showSkills = filter == _ExploreFilter.all || filter == _ExploreFilter.skills;
    final showNetwork = filter == _ExploreFilter.networkSearch;

    final children = <Widget>[];

    if (showJobs) {
      if (jobs.isEmpty && jobSnap.connectionState == ConnectionState.waiting) {
        children.add(const _Loader());
      } else if (jobs.isEmpty && filter == _ExploreFilter.jobs) {
        children.add(const _Note('No jobs yet. Tap + to post one.'));
      } else {
        for (final j in jobs) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 28),
              child: _JobCard(job: j, currentUid: uid),
            ),
          );
        }
      }
    }

    if (showSkills) {
      if (skills.isEmpty && skillSnap.connectionState == ConnectionState.waiting) {
        children.add(const SizedBox.shrink());
      } else if (skills.isEmpty && filter == _ExploreFilter.skills) {
        children.add(const _Note('No skills on this feed. Open Skills hub for the full list.'));
      } else {
        for (final s in skills) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 28),
              child: _ExploreSkillRow(listing: s, currentUid: uid),
            ),
          );
        }
      }
    }

    if (showNetwork) {
      children.add(
        _NetworkSearchSection(
          query: _networkQuery,
          loading: _networkLoading,
          hits: _networkHits,
          currentUid: uid,
        ),
      );
    }

    if (children.isEmpty) {
      children.add(const _Note('Nothing in this filter yet.', center: true));
    }

    return SliverPadding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, bottom),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) => children[i],
          childCount: children.length,
        ),
      ),
    );
  }

  void _openPostMenu(BuildContext context) {
    unawaited(ExpansionAnalytics.log('explore_post_menu_opened', sourceScreen: 'explore'));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.work_outline, color: AppColors.primary),
              title: const Text('Post a job'),
              onTap: () async {
                Navigator.pop(ctx);
                unawaited(ExpansionAnalytics.log('explore_post_job_nav_started', sourceScreen: 'explore'));
                if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'explore_post_job_blocked_suspended')) {
                  return;
                }
                if (context.mounted) context.push('/explore/jobs/create');
              },
            ),
            ListTile(
              leading: const Icon(Icons.psychology_outlined, color: AppColors.primary),
              title: const Text('Offer a skill'),
              onTap: () async {
                Navigator.pop(ctx);
                if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'explore_post_job_blocked_suspended')) {
                  return;
                }
                if (context.mounted) context.push('/explore/skills/create');
              },
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Board pieces (AppExplore / AppMain vocabulary) -------------------------

/// 17/600 tile + job-card title, .01em.
const _tileTitle = TextStyle(
  fontFamily: Cosmic.fontFamily,
  fontSize: 17,
  height: 1.15,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.17,
);

/// The 48px search pill under the title: `rgba(255,255,255,.06)`, 18px
/// `#9a9a9a` magnifier, 14px input.
class _SearchPill extends StatelessWidget {
  const _SearchPill({required this.controller, required this.onChanged});

  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  static const _grey = Color(0xFF9A9A9A);

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Ex.slot,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          const Icon(Icons.search, size: 18, color: _grey),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              cursorColor: Ex.gold,
              style: const TextStyle(
                fontFamily: Cosmic.fontFamily,
                fontSize: 14,
                color: Colors.white,
              ),
              decoration: const InputDecoration.collapsed(
                hintText: 'Search by first or last name',
                hintStyle: TextStyle(
                  fontFamily: Cosmic.fontFamily,
                  fontSize: 14,
                  color: _grey,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 130px coloured tile: 11/700 meta on top, 17/600 title at the bottom.
class _ExploreTile extends StatelessWidget {
  const _ExploreTile({
    required this.color,
    required this.meta,
    required this.title,
    required this.onTap,
  });

  final Color color;
  final String meta;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: Ex.cardRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 130,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: Cosmic.fontFamily,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
                Text(title, style: _tileTitle.copyWith(color: Colors.black)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Outlined skill chip ("Skills in demand"): 12/600, 1px `.26` border, 14px radius.
class _SkillChip extends StatelessWidget {
  const _SkillChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Ex.hairline),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }
}

class _Loader extends StatelessWidget {
  const _Loader();

  @override
  Widget build(BuildContext context) => const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: CircularProgressIndicator(color: Ex.red),
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.center = false});

  final String text;
  final bool center;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.symmetric(vertical: 16, horizontal: center ? 12 : 0),
        child: Text(
          text,
          textAlign: center ? TextAlign.center : TextAlign.start,
          style: Ex.lede,
        ),
      );
}

/// AppMain "Now hiring" tile: glass card with a 3px pink top rule, then a pink
/// eyebrow, poster line and a 40px outline pill under it.
class _JobCard extends StatelessWidget {
  const _JobCard({required this.job, required this.currentUid});

  final ExploreJob job;
  final String? currentUid;

  @override
  Widget build(BuildContext context) {
    final isSelf = currentUid != null && job.authorId == currentUid;
    final meta = [
      if (job.industry != null && job.industry!.isNotEmpty) job.industry!,
      if (job.company != null && job.company!.isNotEmpty) job.company!,
      if (job.location != null && job.location!.isNotEmpty) job.location!,
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExGlassCard(
          topAccent: Ex.pink,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(job.title, style: _tileTitle.copyWith(color: Colors.white)),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(meta, style: Ex.meta),
              ],
              if (job.skillsSeeking.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final s in job.skillsSeeking) _SkillChip(s)],
                ),
              ],
              if (job.description != null && job.description!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  job.description!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Ex.meta,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        const ExEyebrow('Now hiring', color: Ex.pink),
        const SizedBox(height: 6),
        Row(
          children: [
            PosterProfileAvatar(userId: job.authorId, displayNameHint: job.authorName, radius: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (job.authorName != null)
                    GestureDetector(
                      onTap: job.authorId.isEmpty
                          ? null
                          : () => showUserProfileModal(context, userId: job.authorId),
                      child: Text(job.authorName!, style: Ex.cardTitle),
                    ),
                  if (job.createdAt != null)
                    Text(formatRelativeTime(job.createdAt!), style: Ex.meta),
                ],
              ),
            ),
          ],
        ),
        if (!isSelf) ...[
          const SizedBox(height: 10),
          ExPill(
            label: 'Message',
            kind: ExPillKind.outline,
            height: 40,
            onPressed: job.authorId.isEmpty
                ? null
                : () {
                    unawaited(
                      ExpansionAnalytics.log(
                        'explore_job_message_author_clicked',
                        entityId: job.id,
                        sourceScreen: 'explore',
                        attachmentType: 'job',
                      ),
                    );
                    context.push('/messages/direct/${job.authorId}?attach=job&id=${job.id}');
                  },
          ),
        ],
      ],
    );
  }
}

/// AppMain "Skill Swap" tile: teal card with the OFFERS block, then a light
/// teal eyebrow, listing line and a 40px outline pill.
class _ExploreSkillRow extends StatelessWidget {
  const _ExploreSkillRow({required this.listing, required this.currentUid});

  final ExploreSkillListing listing;
  final String? currentUid;

  static const _swapLabel = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 10,
    fontWeight: FontWeight.w500,
    fontStyle: FontStyle.italic,
    letterSpacing: 2.2,
    color: Colors.black,
  );

  static const _swapValue = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 13,
    height: 1.05,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.13,
    color: Colors.black,
  );

  @override
  Widget build(BuildContext context) {
    final isSelf = currentUid != null && listing.authorId == currentUid;
    final meta = [
      if (listing.industry != null && listing.industry!.isNotEmpty) listing.industry!,
      if (listing.location != null && listing.location!.isNotEmpty) listing.location!,
    ].join(' · ');
    final offers = listing.skillsOffering.isNotEmpty
        ? listing.skillsOffering.join(' · ')
        : listing.title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(color: Ex.teal, borderRadius: Ex.cardRadius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('OFFERS', style: _swapLabel),
              const SizedBox(height: 3),
              Text(offers, style: _swapValue),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const ExEyebrow('Skill swap', color: Ex.tealLight),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PosterProfileAvatar(userId: listing.authorId, displayNameHint: listing.authorName, radius: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(listing.title, style: Ex.cardTitle),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(meta, style: Ex.meta),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (listing.summary != null && listing.summary!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            listing.summary!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Ex.meta,
          ),
        ],
        if (!isSelf) ...[
          const SizedBox(height: 10),
          ExPill(
            label: 'Message',
            kind: ExPillKind.outline,
            height: 40,
            onPressed: listing.authorId.isEmpty
                ? null
                : () {
                    unawaited(
                      ExpansionAnalytics.log(
                        'explore_skill_message_author_clicked',
                        entityId: listing.id,
                        sourceScreen: 'explore',
                        attachmentType: 'skill',
                      ),
                    );
                    context.push(
                      '/messages/direct/${listing.authorId}?attach=skill&id=${listing.id}',
                    );
                  },
          ),
        ],
      ],
    );
  }
}

/// Network search results (the search pill itself sits under the title).
class _NetworkSearchSection extends StatelessWidget {
  const _NetworkSearchSection({
    required this.query,
    required this.loading,
    required this.hits,
    required this.currentUid,
  });

  final String query;
  final bool loading;
  final List<NetworkMemberHit> hits;
  final String? currentUid;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading)
            const _Loader()
          else if (query.length < 2)
            const _Note('Enter at least 2 characters to search.')
          else if (hits.isEmpty)
            const _Note('No members match that search.')
          else
            for (final h in hits) _NetworkMemberCard(hit: h, currentUid: currentUid),
        ],
      ),
    );
  }
}

/// AppMatches list row: 56px avatar, 14/700 name, 12px muted meta, rule under.
class _NetworkMemberCard extends StatelessWidget {
  const _NetworkMemberCard({required this.hit, required this.currentUid});

  final NetworkMemberHit hit;
  final String? currentUid;

  @override
  Widget build(BuildContext context) {
    final isSelf = currentUid != null && hit.uid == currentUid;
    final meta = [
      if (hit.profession != null && hit.profession!.isNotEmpty) hit.profession!,
      if (hit.locationLine != null && hit.locationLine!.isNotEmpty) hit.locationLine!,
    ].join(' · ');
    return InkWell(
      onTap: () {
        unawaited(
          ExpansionAnalytics.log(
            'explore_network_member_profile_opened',
            entityId: hit.uid,
            sourceScreen: 'explore',
          ),
        );
        showUserProfileModal(context, userId: hit.uid);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Ex.rule)),
        ),
        child: Row(
          children: [
            PosterProfileAvatar(userId: hit.uid, displayNameHint: hit.displayName, radius: 28),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hit.displayName,
                    style: const TextStyle(
                      fontFamily: Cosmic.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(meta, style: Ex.meta, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (isSelf)
              Text('You', style: Ex.meta.copyWith(fontWeight: FontWeight.w500))
            else
              ExPill(
                label: 'Message',
                kind: ExPillKind.outline,
                height: 40,
                expand: false,
                onPressed: () {
                  unawaited(
                    ExpansionAnalytics.log(
                      'explore_network_member_message_clicked',
                      entityId: hit.uid,
                      sourceScreen: 'explore',
                      attachmentType: 'dm',
                    ),
                  );
                  context.push('/messages/direct/${hit.uid}');
                },
              ),
          ],
        ),
      ),
    );
  }
}
