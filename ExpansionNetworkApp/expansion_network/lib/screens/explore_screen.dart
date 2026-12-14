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
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import '../widgets/user_profile_modal.dart';

/// Explore tab — `VIEWS.explore` of the Expansion redesign mockup: headline,
/// search, People / Skills / Jobs segments, then member rows (`.list-row`),
/// skill cards (`.w-skill`) or job cards (`.w-job`). Tapping a card opens the
/// listing detail (`VIEWS.post`) as a sheet.
///
/// Active segment is read from [GoRouterState] (`/explore?filter=jobs|skills|network`) so deep links
/// from Home and elsewhere stay in sync with [StatefulShellRoute] branch state. No filter means
/// People (the mockup's default segment; Home's search icon lands here).
class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});

  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

enum _ExploreFilter { networkSearch, skills, jobs }

const _segmentLabels = ['People', 'Skills', 'Jobs'];

class _ExploreScreenState extends State<ExploreScreen> {
  final _repo = ExploreListingsRepository();
  final _profileRepo = UserProfileRepository();
  final _searchController = TextEditingController();
  Timer? _networkDebounce;
  Timer? _searchQueryAnalyticsDebounce;
  String _networkQuery = '';
  String _listingQuery = '';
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
      default:
        return _ExploreFilter.networkSearch;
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
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('explore_screen_started', sourceScreen: 'explore'));
    });
  }

  void _onSearchChanged(_ExploreFilter filter, String value) {
    if (filter != _ExploreFilter.networkSearch) {
      // Skills / Jobs: narrow the loaded listings on this device.
      setState(() => _listingQuery = value.trim().toLowerCase());
      return;
    }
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

  /// Same analytics + navigation the old filter tabs ran.
  void _selectFilter(BuildContext context, _ExploreFilter from, _ExploreFilter to) {
    if (from == to) return;
    unawaited(
      ExpansionAnalytics.log(
        'explore_filter_changed',
        sourceScreen: 'explore',
        extra: <String, Object?>{'from': from.name, 'to': to.name},
      ),
    );
    switch (to) {
      case _ExploreFilter.jobs:
        context.go('/explore?filter=jobs');
      case _ExploreFilter.skills:
        context.go('/explore?filter=skills');
      case _ExploreFilter.networkSearch:
        context.go('/explore?filter=network');
        if (_searchController.text.trim().length >= 2) {
          _runNetworkSearch(_searchController.text);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final filter = _filterFor(context);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: StreamBuilder<List<ExploreJob>>(
          stream: _repo.watchJobs(),
          builder: (context, jobSnap) {
            return StreamBuilder<List<ExploreSkillListing>>(
              stream: _repo.watchSkillListings(),
              builder: (context, skillSnap) {
                final children = <Widget>[
                  const Padding(
                    padding: EdgeInsets.only(top: 6, bottom: 14),
                    child: Text('Explore', style: Xr.headline),
                  ),
                  XrSearchField(
                    controller: _searchController,
                    hint: switch (filter) {
                      _ExploreFilter.networkSearch => 'Search members by name',
                      _ExploreFilter.skills => 'Search skills',
                      _ExploreFilter.jobs => 'Search jobs',
                    },
                    onChanged: (v) => _onSearchChanged(filter, v),
                  ),
                  const SizedBox(height: 12),
                  XrSegments(
                    labels: _segmentLabels,
                    index: filter.index,
                    onSelect: (i) => _selectFilter(context, filter, _ExploreFilter.values[i]),
                  ),
                  ..._content(context, filter, uid, jobSnap, skillSnap),
                ];
                return ListView(
                  padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, Xr.tabClearance),
                  children: children,
                );
              },
            );
          },
        ),
      ),
    );
  }

  bool _matches(Iterable<String?> fields) {
    if (_listingQuery.isEmpty) return true;
    for (final f in fields) {
      if (f != null && f.toLowerCase().contains(_listingQuery)) return true;
    }
    return false;
  }

  List<Widget> _content(
    BuildContext context,
    _ExploreFilter filter,
    String? uid,
    AsyncSnapshot<List<ExploreJob>> jobSnap,
    AsyncSnapshot<List<ExploreSkillListing>> skillSnap,
  ) {
    if (filter == _ExploreFilter.networkSearch) {
      return [
        _MatchesRow(onTap: () => context.push('/matching')),
        _NetworkSearchSection(
          query: _networkQuery,
          loading: _networkLoading,
          hits: _networkHits,
          currentUid: uid,
        ),
      ];
    }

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
      return [XrEmpty('${jobSnap.error ?? skillSnap.error}')];
    }

    if (filter == _ExploreFilter.jobs) {
      final all = jobSnap.data ?? [];
      if (all.isEmpty && jobSnap.connectionState == ConnectionState.waiting) {
        return const [XrLoading()];
      }
      if (all.isEmpty) return const [XrEmpty('No jobs yet. Tap + to post one.')];
      final jobs = all
          .where((j) => _matches([j.title, j.company, j.location, j.industry, j.description, j.authorName, ...j.skillsSeeking]))
          .toList();
      if (jobs.isEmpty) return const [XrEmpty('No jobs match that search.')];
      return [
        const SizedBox(height: 16),
        for (var i = 0; i < jobs.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _JobCard(job: jobs[i], onTap: () => _showListingSheet(context, _Listing.job(jobs[i]), uid)),
        ],
      ];
    }

    final all = skillSnap.data ?? [];
    if (all.isEmpty && skillSnap.connectionState == ConnectionState.waiting) {
      return const [XrLoading()];
    }
    if (all.isEmpty) return const [XrEmpty('No skill listings yet. Tap + to offer one.')];
    final skills = all
        .where((s) => _matches([s.title, s.summary, s.location, s.industry, s.authorName, ...s.skillsOffering]))
        .toList();
    if (skills.isEmpty) return const [XrEmpty('No skills match that search.')];
    return [
      const SizedBox(height: 16),
      for (var i = 0; i < skills.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        _SkillCard(listing: skills[i], onTap: () => _showListingSheet(context, _Listing.skill(skills[i]), uid)),
      ],
    ];
  }
}

// ---- Pieces ----------------------------------------------------------------

String _join(List<String?> parts) => parts.where((p) => p != null && p.trim().isNotEmpty).join(' · ');

/// The app's member matching (`/matching`) — no slot in the mockup, kept as a
/// chip row at the top of People.
class _MatchesRow extends StatelessWidget {
  const _MatchesRow({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: XrChip(
        onTap: onTap,
        child: const Row(
          children: [
            XrIcon('spark', size: 18, color: Xr.accentText),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Matches', style: TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
                  Text('Run matching', style: Xr.captionPlain),
                ],
              ),
            ),
            XrIcon('chev', size: 18, color: Xr.muted),
          ],
        ),
      ),
    );
  }
}

/// `.w-job` card: label, title, meta line.
class _JobCard extends StatelessWidget {
  const _JobCard({required this.job, required this.onTap});

  final ExploreJob job;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final meta = _join([job.company, job.location, job.industry]);
    return XrTile(
      kind: XrTileKind.job,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const XrTileLabel('Job', icon: 'brief'),
          Text(job.title, style: Xr.wTitle),
          if (meta.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(meta, style: Xr.wMeta.copyWith(color: const Color(0xBFFFFFFF))),
            ),
          if (job.skillsSeeking.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Seeking: ${job.skillsSeeking.join(' · ')}', style: Xr.wMeta, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
        ],
      ),
    );
  }
}

/// `.w-skill` card: label, title, poster row.
class _SkillCard extends StatelessWidget {
  const _SkillCard({required this.listing, required this.onTap});

  final ExploreSkillListing listing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = listing.authorName ?? '';
    final meta = _join([listing.authorName, listing.location]);
    return XrTile(
      kind: XrTileKind.skill,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XrTileLabel(_join(['Skill', listing.industry]), icon: 'swap', color: Xr.tealText),
          Text(listing.title, style: Xr.wTitle),
          if (listing.skillsOffering.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Offers: ${listing.skillsOffering.join(' · ')}', style: Xr.wMeta, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          if (meta.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(
                children: [
                  XrAvatar(name: name.isEmpty ? '?' : name, seed: listing.authorId, size: XrAvatarSize.xs),
                  const SizedBox(width: 8),
                  Expanded(child: Text(meta, style: Xr.wMeta, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Network search results under the segments.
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
    if (loading) return const XrLoading();
    if (query.length < 2) {
      return const Padding(
        padding: EdgeInsets.only(top: 20),
        child: Text(
          'Type at least 2 characters. Search matches first and last names on member profiles.',
          style: Xr.caption,
        ),
      );
    }
    if (hits.isEmpty) return const XrEmpty('No members match that search.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XrSection(hits.length == 1 ? '1 person' : '${hits.length} people', margin: const EdgeInsets.only(top: 20, bottom: 4)),
        for (var i = 0; i < hits.length; i++)
          _NetworkMemberRow(hit: hits[i], currentUid: currentUid, last: i == hits.length - 1),
      ],
    );
  }
}

/// `.list-row`: avatar, name, profession · location, Message.
class _NetworkMemberRow extends StatelessWidget {
  const _NetworkMemberRow({required this.hit, required this.currentUid, required this.last});

  final NetworkMemberHit hit;
  final String? currentUid;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final isSelf = currentUid != null && hit.uid == currentUid;
    return XrListRow(
      last: last,
      leading: XrAvatar(name: hit.displayName, seed: hit.uid, size: XrAvatarSize.sm),
      title: hit.displayName,
      subtitle: _join([hit.profession, hit.locationLine]),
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
      trailing: isSelf
          ? const Text('You', style: Xr.listSub)
          : XrPill(
              label: 'Message',
              small: true,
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
    );
  }
}

// ---- Listing detail (VIEWS.post) --------------------------------------------

/// The real fields a job or skill listing shares, for the detail sheet.
class _Listing {
  const _Listing({
    required this.isJob,
    required this.id,
    required this.title,
    required this.authorId,
    this.authorName,
    this.industry,
    this.location,
    this.company,
    this.body,
    this.skills = const [],
    this.createdAt,
  });

  factory _Listing.job(ExploreJob j) => _Listing(
        isJob: true,
        id: j.id,
        title: j.title,
        authorId: j.authorId,
        authorName: j.authorName,
        industry: j.industry,
        location: j.location,
        company: j.company,
        body: j.description,
        skills: j.skillsSeeking,
        createdAt: j.createdAt,
      );

  factory _Listing.skill(ExploreSkillListing s) => _Listing(
        isJob: false,
        id: s.id,
        title: s.title,
        authorId: s.authorId,
        authorName: s.authorName,
        industry: s.industry,
        location: s.location,
        body: s.summary,
        skills: s.skillsOffering,
        createdAt: s.createdAt,
      );

  final bool isJob;
  final String id;
  final String title;
  final String authorId;
  final String? authorName;
  final String? industry;
  final String? location;
  final String? company;
  final String? body;
  final List<String> skills;
  final DateTime? createdAt;
}

void _showListingSheet(BuildContext context, _Listing l, String? currentUid) {
  final isSelf = currentUid != null && l.authorId == currentUid;
  final name = (l.authorName ?? '').trim();
  final first = name.isEmpty ? '' : name.split(RegExp(r'\s+')).first;
  final canMessage = !isSelf && l.authorId.isNotEmpty;

  void message(BuildContext sheetCtx) {
    Navigator.of(sheetCtx).pop();
    unawaited(
      ExpansionAnalytics.log(
        l.isJob ? 'explore_job_message_author_clicked' : 'explore_skill_message_author_clicked',
        entityId: l.id,
        sourceScreen: 'explore',
        attachmentType: l.isJob ? 'job' : 'skill',
      ),
    );
    context.push('/messages/direct/${l.authorId}?attach=${l.isJob ? 'job' : 'skill'}&id=${l.id}');
  }

  void openPoster(BuildContext sheetCtx) {
    Navigator.of(sheetCtx).pop();
    showUserProfileModal(context, userId: l.authorId);
  }

  const capStyle = TextStyle(fontFamily: Xr.font, fontSize: 11, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, letterSpacing: 1, color: Xr.faint);
  final location = (l.location ?? '').trim();
  final body = (l.body ?? '').trim();

  showXrSheet<void>(
    context,
    builder: (sheetCtx) => SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          Center(
            child: XrEyebrow(
              _join([l.isJob ? 'Job' : 'Skill', l.industry]),
              center: true,
              color: l.isJob ? Xr.accentText : Xr.tealText,
            ),
          ),
          const SizedBox(height: 12),
          Text(l.title, textAlign: TextAlign.center, style: Xr.headline),
          if (location.isNotEmpty || l.createdAt != null) ...[
            const SizedBox(height: 14),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 24,
              runSpacing: 6,
              children: [
                if (location.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const XrIcon('pin', size: 12, color: Xr.faint),
                      const SizedBox(width: 4),
                      Text(location.toUpperCase(), style: capStyle),
                    ],
                  ),
                if (l.createdAt != null) Text('Posted ${formatRelativeTime(l.createdAt)}'.toUpperCase(), style: capStyle),
              ],
            ),
          ],
          const XrHair(margin: EdgeInsets.only(top: 22)),
          if (body.isNotEmpty) ...[
            XrSerifCap(l.isJob ? 'About the role' : 'What’s offered'),
            Text(body, style: Xr.bodyText),
          ],
          if (l.skills.isNotEmpty) ...[
            XrSerifCap(l.isJob ? 'Skills seeking' : 'Skills offered'),
            XrTags(children: [for (final s in l.skills) XrTag(s)]),
          ],
          const XrSerifCap('Posted by'),
          XrChip(
            onTap: l.authorId.isEmpty ? null : () => openPoster(sheetCtx),
            child: Row(
              children: [
                XrAvatar(name: name.isEmpty ? '?' : name, seed: l.authorId, size: XrAvatarSize.sm),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isSelf ? '${name.isEmpty ? 'Member' : name} (you)' : (name.isEmpty ? 'Member' : name),
                        style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
                      ),
                      if ((l.company ?? '').trim().isNotEmpty) Text(l.company!.trim(), style: Xr.captionPlain),
                    ],
                  ),
                ),
                if (l.authorId.isNotEmpty) const XrIcon('chev', size: 18, color: Xr.muted),
              ],
            ),
          ),
          if (canMessage) ...[
            const SizedBox(height: 24),
            XrPill(
              label: first.isEmpty ? 'Message' : 'Message $first',
              icon: 'msg',
              block: true,
              onPressed: () => message(sheetCtx),
            ),
          ],
        ],
      ),
    ),
  );
}
