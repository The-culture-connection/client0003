import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/explore_job.dart';
import '../models/explore_skill_listing.dart';
import '../models/feed_post.dart';
import '../models/group_thread_firestore.dart';
import '../models/mortar_info_post.dart';
import '../services/explore_listings_repository.dart';
import '../services/feed_posts_repository.dart';
import '../services/group_thread_repository.dart';
import '../services/mortar_info_repository.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';
import '../utils/safe_launch_url.dart';
import '../widgets/expansion_shell.dart';
import '../widgets/mortar_info_feed_tile.dart' show mortarInfoRelativeTime;

/// Square storefront for Mortar merch (opens in browser / in-app web view).
const _kMortarShopUrl = 'https://brick-walnut-hills.square.site/s/shop';

/// The Expansion home board — Claude Design "Current app style" ›
/// AppMain.dc.html: "‹ MORTARVERSE" exit + header icons, the EXPANSION
/// wordmark, underline filter tabs, and a two-column board of tiles.
///
/// Every tile is fed by the same streams the previous home used (MORTAR info,
/// latest job and skill, recent posts, your communities) plus the smart
/// matching and shop entries; the tabs only filter which tiles show.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Filter { all, jobs, skills, people, groups }

const _filterLabels = {
  _Filter.all: 'For You',
  _Filter.jobs: 'Jobs',
  _Filter.skills: 'Skills',
  _Filter.people: 'People',
  _Filter.groups: 'Groups',
};

class _HomeScreenState extends State<HomeScreen> {
  _Filter _filter = _Filter.all;

  // Streams are created once so switching tabs doesn't resubscribe.
  final _groupsStream = GroupThreadRepository().watchGroups();
  final _postsStream = FeedPostsRepository().watchPosts(limit: 2);
  final _mortarStream = MortarInfoRepository().watchPublishedPosts(limit: 1);
  final _jobsStream = ExploreListingsRepository().watchJobs();
  final _skillsStream = ExploreListingsRepository().watchSkillListings();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('home_screen_started', sourceScreen: 'home'));
    });
  }

  Future<void> _createPost() async {
    unawaited(
      ExpansionAnalytics.log('home_create_post_fab_clicked', sourceScreen: 'home'),
    );
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'home_create_post_blocked_suspended')) {
      return;
    }
    if (mounted) context.push('/feed/post/create');
  }

  Future<void> _openShop() async {
    final ok = await safeLaunchExternalUrl(
      Uri.parse(_kMortarShopUrl),
      messengerContext: context,
      userFailureMessage: 'Could not open MORTAR shop',
    );
    if (ok && mounted) {
      await ExpansionAnalytics.log(
        'home_mortar_shop_opened',
        entityId: 'mortar_shop_square',
        sourceScreen: 'home',
      );
    }
  }

  bool _show(Set<_Filter> tags) => _filter == _Filter.all || tags.contains(_filter);

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[
      if (_show({_Filter.people}))
        _SmartMatchTile(onRun: () => context.push('/matching')),
      if (_show({}))
        _MortarInfoTile(stream: _mortarStream),
      if (_show({_Filter.jobs}))
        _JobTile(stream: _jobsStream),
      if (_show({_Filter.skills}))
        _SkillTile(stream: _skillsStream),
      if (_show({}))
        _PostsTile(stream: _postsStream, onCreate: _createPost),
      if (_show({}))
        _ShopTile(onOpen: _openShop),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _BoardHeader(onCreate: _createPost),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    const SliverPadding(
                      padding: EdgeInsets.fromLTRB(20, 6, 20, 0),
                      sliver: SliverToBoxAdapter(
                        child: Text('EXPANSION', style: Ex.wordmark),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: ExUnderlineTabs(
                        labels: [for (final f in _Filter.values) _filterLabels[f]!],
                        index: _filter.index,
                        onSelect: (i) {
                          final f = _Filter.values[i];
                          unawaited(
                            ExpansionAnalytics.log(
                              'home_board_filter_selected',
                              sourceScreen: 'home',
                              extra: <String, Object?>{'filter': f.name},
                            ),
                          );
                          setState(() => _filter = f);
                        },
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      sliver: SliverToBoxAdapter(child: _Masonry(children: tiles)),
                    ),
                    // Groups come from one stream and fan out into several
                    // tiles, so they get their own masonry after the rest.
                    if (_show({_Filter.groups}))
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        sliver: SliverToBoxAdapter(
                          child: _GroupTiles(stream: _groupsStream),
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: SizedBox(height: ExTabBar.clearance(context) + 16),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

class _BoardHeader extends StatelessWidget {
  const _BoardHeader({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Row(
        children: [
          ExMortarverseBackLink(
            onTap: () {
              unawaited(
                ExpansionAnalytics.log('expansion_exit_to_mortarverse_clicked', sourceScreen: 'main_shell'),
              );
              context.go('/mortarverse');
            },
          ),
          const Spacer(),
          // Kept from the old floating overlay: the only standing way to
          // replay the coach-mark tour.
          _HeaderIcon(
            icon: Icons.help_outline_rounded,
            label: 'How the Networking Hall works',
            onTap: ExpansionShell.replayTour,
          ),
          _HeaderIcon(
            icon: Icons.search_rounded,
            label: 'Search',
            onTap: () => context.go('/explore'),
          ),
          _HeaderIcon(
            icon: Icons.mail_outline_rounded,
            label: 'Inbox',
            onTap: () => context.go('/commons/messages'),
          ),
          _HeaderIcon(
            icon: Icons.add_rounded,
            label: 'Create a post',
            onTap: onCreate,
          ),
          Semantics(
            button: true,
            label: 'Your profile',
            child: InkWell(
              onTap: () => context.go('/commons/profile'),
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(
                      color: Ex.gold,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      _initials(user),
                      style: const TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _initials(User? u) {
    final source = (u?.displayName?.trim().isNotEmpty ?? false)
        ? u!.displayName!.trim()
        : (u?.email ?? '');
    final parts = source.split(RegExp(r'[\s@._-]+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
}

class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 40,
      height: 44,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: label,
        onPressed: onTap,
        icon: Icon(icon, size: 22, color: Colors.white),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Layout
// ---------------------------------------------------------------------------

/// Two columns, 12px apart, tiles 22px apart — CSS `column-count: 2` order:
/// alternating left/right keeps the reading order close to the design's.
class _Masonry extends StatelessWidget {
  const _Masonry({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final left = <Widget>[];
    final right = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      (i.isEven ? left : right).add(
        Padding(padding: const EdgeInsets.only(bottom: 22), child: children[i]),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: left)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: right)),
      ],
    );
  }
}

/// The caption stack under a tile: eyebrow, 14/700 title, 12px meta.
class _Caption extends StatelessWidget {
  const _Caption({
    required this.eyebrow,
    required this.eyebrowColor,
    required this.title,
    this.meta,
  });

  final String eyebrow;
  final Color eyebrowColor;
  final String title;
  final String? meta;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        ExEyebrow(eyebrow, color: eyebrowColor),
        const SizedBox(height: 3),
        Text(title, style: Ex.cardTitle, maxLines: 3, overflow: TextOverflow.ellipsis),
        if (meta != null && meta!.isNotEmpty) ...[
          const SizedBox(height: 3),
          Text(meta!, style: Ex.meta, maxLines: 2, overflow: TextOverflow.ellipsis),
        ],
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: Ex.red),
          ),
        ),
      );
}

/// Logs a home stream error once per tile — same event and keys as before.
void _logStreamError(String key, String code, Object err) {
  SchedulerBinding.instance.addPostFrameCallback((_) {
    unawaited(
      ExpansionAnalytics.log(
        'home_stream_load_error',
        sourceScreen: 'home',
        extra: <String, Object?>{
          'stream_key': key,
          ...ExpansionAnalytics.errorExtras(err, code: code),
        },
      ),
    );
  });
}

// ---------------------------------------------------------------------------
// Tiles
// ---------------------------------------------------------------------------

/// AppMain's pink "Smart Match" tile, carrying the old welcome card's action.
class _SmartMatchTile extends StatelessWidget {
  const _SmartMatchTile({required this.onRun});

  final VoidCallback onRun;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 14),
          decoration: const BoxDecoration(color: Ex.pink, borderRadius: Ex.cardRadius),
          child: Column(
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: const BoxDecoration(color: Color(0xFF7A1A20), shape: BoxShape.circle),
                child: const Icon(Icons.people_alt_rounded, size: 40, color: Color(0xFFFFD0D4)),
              ),
              const SizedBox(height: 12),
              const ExEyebrow('Welcome back', color: Colors.black),
            ],
          ),
        ),
        const _Caption(
          eyebrow: 'Smart Match',
          eyebrowColor: Ex.pink,
          title: 'Discover new opportunities',
          meta: 'Meet members who need what you offer.',
        ),
        const SizedBox(height: 10),
        ExPill(label: 'Run smart matching', height: 40, onPressed: onRun),
      ],
    );
  }
}

/// AppMain's "From MORTAR" picture tile, fed by MORTAR info.
class _MortarInfoTile extends StatefulWidget {
  const _MortarInfoTile({required this.stream});

  final Stream<List<MortarInfoPost>> stream;

  @override
  State<_MortarInfoTile> createState() => _MortarInfoTileState();
}

class _MortarInfoTileState extends State<_MortarInfoTile> {
  bool _errorLogged = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<MortarInfoPost>>(
      stream: widget.stream,
      builder: (context, snap) {
        if (snap.hasError) {
          if (!_errorLogged) {
            _errorLogged = true;
            _logStreamError('mortar_info_posts', 'mortar_info', snap.error!);
          }
          return ExGlassCard(
            child: Text('Could not load updates.\n${_shortError(snap.error)}', style: Ex.meta),
          );
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const _Loading();
        }
        final posts = snap.data ?? [];
        void open() => context.push('/mortar-feed');

        if (posts.isEmpty) {
          return GestureDetector(
            onTap: open,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AspectRatio(aspectRatio: 1, child: _PictureSlot(icon: Icons.campaign_outlined)),
                const _Caption(
                  eyebrow: 'From MORTAR',
                  eyebrowColor: Ex.gold,
                  title: 'Your MORTAR HQ',
                  meta: 'News, newsletters, and media from the team will land here.',
                ),
              ],
            ),
          );
        }

        final latest = posts.first;
        final headline =
            latest.title.trim().isNotEmpty ? latest.title.trim() : _bodyPreview(latest.body, 72);
        final thumb = _firstImageUrl(latest);
        final metaParts = <String>[
          mortarInfoRelativeTime(latest.createdAt),
          if (latest.hasNewsletterLink) 'Newsletter',
          if (latest.media.isNotEmpty)
            latest.media.length == 1
                ? (latest.media.first.isVideo ? 'Video' : 'Photo')
                : '${latest.media.length} media',
        ].where((s) => s.isNotEmpty).toList();

        return GestureDetector(
          onTap: open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: Ex.cardRadius,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thumb != null && thumb.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: thumb,
                          fit: BoxFit.cover,
                          placeholder: (_, __) => const _PictureSlot(icon: Icons.campaign_outlined),
                          errorWidget: (_, __, ___) => const _PictureSlot(icon: Icons.campaign_outlined),
                        )
                      else
                        const _PictureSlot(icon: Icons.campaign_outlined),
                      if (latest.media.any((m) => m.isVideo))
                        const Center(
                          child: Icon(Icons.play_circle_fill, size: 40, color: Color(0xEBFFFFFF)),
                        ),
                      if (_mortarPostIsNew(latest.createdAt))
                        const Positioned(top: 10, left: 10, child: _NewBadge()),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Row(
                children: [
                  Icon(Icons.auto_awesome, size: 12, color: Colors.white),
                  SizedBox(width: 6),
                  Text(
                    'From MORTAR',
                    style: TextStyle(fontFamily: 'Poppins', fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(headline, style: Ex.cardTitle, maxLines: 3, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 3),
              Text(metaParts.join(' · '), style: Ex.meta),
            ],
          ),
        );
      },
    );
  }
}

/// AppMain's "Now Hiring" tile: bordered glass card, 3px pink top rule.
class _JobTile extends StatefulWidget {
  const _JobTile({required this.stream});

  final Stream<List<ExploreJob>> stream;

  @override
  State<_JobTile> createState() => _JobTileState();
}

class _JobTileState extends State<_JobTile> {
  bool _errorLogged = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ExploreJob>>(
      stream: widget.stream,
      builder: (context, snap) {
        void open() => context.go('/explore?filter=jobs');
        if (snap.hasError) {
          if (!_errorLogged) {
            _errorLogged = true;
            _logStreamError('explore_jobs_preview', 'explore_jobs', snap.error!);
          }
          return ExGlassCard(child: Text('Couldn’t load jobs.\n${snap.error}', style: Ex.meta));
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const _Loading();
        }
        final list = snap.data ?? [];
        final j = list.isNotEmpty ? list.first : null;
        final detail = j == null
            ? 'Open Explore to post a job.'
            : [
                if (j.skillsSeeking.isNotEmpty) j.skillsSeeking.join(' · '),
                if (j.industry != null && j.industry!.isNotEmpty) j.industry!,
              ].join(' · ');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              onTap: open,
              child: ExGlassCard(
                topAccent: Ex.pink,
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      j?.title ?? 'No jobs yet',
                      style: const TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 17,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.17,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(detail, style: Ex.meta, maxLines: 3, overflow: TextOverflow.ellipsis),
                    ],
                  ],
                ),
              ),
            ),
            _Caption(
              eyebrow: 'Now Hiring',
              eyebrowColor: Ex.pink,
              title: (j?.company?.trim().isNotEmpty ?? false)
                  ? j!.company!.trim()
                  : (j?.authorName?.trim().isNotEmpty ?? false)
                      ? j!.authorName!.trim()
                      : 'Jobs',
              meta: j?.location,
            ),
            const SizedBox(height: 10),
            ExPill(label: 'See jobs', height: 40, kind: ExPillKind.outline, onPressed: open),
          ],
        );
      },
    );
  }
}

/// AppMain's teal "Skill Swap" tile.
class _SkillTile extends StatefulWidget {
  const _SkillTile({required this.stream});

  final Stream<List<ExploreSkillListing>> stream;

  @override
  State<_SkillTile> createState() => _SkillTileState();
}

class _SkillTileState extends State<_SkillTile> {
  bool _errorLogged = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<ExploreSkillListing>>(
      stream: widget.stream,
      builder: (context, snap) {
        void open() => context.go('/explore?filter=skills');
        if (snap.hasError) {
          if (!_errorLogged) {
            _errorLogged = true;
            _logStreamError('explore_skills_preview', 'explore_skills', snap.error!);
          }
          return ExGlassCard(child: Text('Couldn’t load skills.\n${snap.error}', style: Ex.meta));
        }
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const _Loading();
        }
        final list = snap.data ?? [];
        final s = list.isNotEmpty ? list.first : null;
        const small = TextStyle(
          fontFamily: 'Poppins',
          fontSize: 13,
          height: 1.05,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.13,
          color: Colors.black,
        );
        final where = s == null
            ? ''
            : [
                if (s.industry != null && s.industry!.isNotEmpty) s.industry!,
                if (s.location != null && s.location!.isNotEmpty) s.location!,
              ].join(' · ');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              onTap: open,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: const BoxDecoration(color: Ex.teal, borderRadius: Ex.cardRadius),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const ExEyebrow('Offers', color: Colors.black),
                    const SizedBox(height: 3),
                    Text(
                      s == null
                          ? 'No skills yet'
                          : (s.skillsOffering.isNotEmpty ? s.skillsOffering.join(' · ') : s.title),
                      style: small,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (where.isNotEmpty) ...[
                      Container(
                        height: 1,
                        margin: const EdgeInsets.symmetric(vertical: 12),
                        color: const Color(0x59000000),
                      ),
                      const ExEyebrow('Where', color: Colors.black),
                      const SizedBox(height: 3),
                      Text(where, style: small, maxLines: 2, overflow: TextOverflow.ellipsis),
                    ],
                  ],
                ),
              ),
            ),
            _Caption(
              eyebrow: 'Skill Swap',
              eyebrowColor: Ex.tealLight,
              title: s?.title ?? 'Offer a skill',
              meta: s == null ? 'Open Explore to offer a skill.' : s.authorName,
            ),
            const SizedBox(height: 10),
            ExPill(label: 'See skills', height: 40, kind: ExPillKind.outline, onPressed: open),
          ],
        );
      },
    );
  }
}

/// Recent posts, in AppMain's "Help Wanted" tile style (teal-bordered card
/// with the post text, caption underneath).
class _PostsTile extends StatefulWidget {
  const _PostsTile({required this.stream, required this.onCreate});

  final Stream<List<FeedPost>> stream;
  final VoidCallback onCreate;

  @override
  State<_PostsTile> createState() => _PostsTileState();
}

class _PostsTileState extends State<_PostsTile> {
  bool _errorLogged = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<FeedPost>>(
      stream: widget.stream,
      builder: (context, snap) {
        if (snap.hasError) {
          if (!_errorLogged) {
            _errorLogged = true;
            _logStreamError('recent_activity_posts', 'feed_posts', snap.error!);
          }
          return ExGlassCard(child: Text('Could not load posts.\n${snap.error}', style: Ex.meta));
        }
        if (!snap.hasData) return const _Loading();
        final posts = snap.data!;
        if (posts.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: Ex.cardRadius,
                  border: Border.all(color: Ex.teal),
                ),
                child: const Text(
                  'No posts yet. Share an update with a photo or note.',
                  style: TextStyle(fontFamily: 'Poppins', fontSize: 13, height: 1.45),
                ),
              ),
              const _Caption(eyebrow: 'Recent Activity', eyebrowColor: Ex.tealLight, title: 'Be the first'),
              const SizedBox(height: 10),
              ExPill(label: 'Create post', height: 40, kind: ExPillKind.teal, onPressed: widget.onCreate),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < posts.length; i++) ...[
              if (i > 0) const SizedBox(height: 22),
              _PostCard(post: posts[i]),
            ],
            const SizedBox(height: 10),
            ExPill(
              label: 'View all posts',
              height: 40,
              kind: ExPillKind.teal,
              onPressed: () => context.push('/posts'),
            ),
          ],
        );
      },
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({required this.post});

  final FeedPost post;

  @override
  Widget build(BuildContext context) {
    void open() {
      unawaited(
        ExpansionAnalytics.log(
          'home_feed_post_preview_opened',
          entityId: post.id,
          sourceScreen: 'home',
        ),
      );
      context.push('/feed/post/${post.id}');
    }

    final text = post.postDetails.trim().isNotEmpty ? post.postDetails.trim() : post.postTitle.trim();
    return GestureDetector(
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: Ex.cardRadius,
              border: Border.all(color: Ex.teal),
            ),
            child: Text(
              text.isEmpty ? 'Tap to read' : text,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontFamily: 'Poppins', fontSize: 13, height: 1.45),
            ),
          ),
          _Caption(
            eyebrow: post.postCategory.trim().isNotEmpty ? post.postCategory : 'Post',
            eyebrowColor: Ex.tealLight,
            title: post.postTitle.trim().isNotEmpty ? post.postTitle.trim() : post.authorName,
            meta: post.postTitle.trim().isNotEmpty ? post.authorName : null,
          ),
        ],
      ),
    );
  }
}

/// The MORTAR shop entry, in AppMain's glass-card-with-texture style.
class _ShopTile extends StatelessWidget {
  const _ShopTile({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          onTap: onOpen,
          child: ClipRRect(
            borderRadius: Ex.cardRadius,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0x13FFFFFF), Color(0x03FFFFFF)],
                ),
                borderRadius: Ex.cardRadius,
                border: Border.all(color: Ex.hairline),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(14, 16, 14, 10),
                    child: Text(
                      'MORTAR Shop',
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        fontSize: 17,
                        height: 1.15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  ExTexture.yellow(height: 46),
                ],
              ),
            ),
          ),
        ),
        const _Caption(eyebrow: 'Merch', eyebrowColor: Ex.gold, title: 'Rep the crew'),
        const SizedBox(height: 10),
        ExPill(label: 'Open shop', height: 40, kind: ExPillKind.gold, onPressed: onOpen),
      ],
    );
  }
}

/// Your communities, one AppMain "Group" tile each (up to six).
class _GroupTiles extends StatefulWidget {
  const _GroupTiles({required this.stream});

  final Stream<List<FsGroup>> stream;

  @override
  State<_GroupTiles> createState() => _GroupTilesState();
}

class _GroupTilesState extends State<_GroupTiles> {
  bool _errorLogged = false;

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return StreamBuilder<List<FsGroup>>(
      stream: widget.stream,
      builder: (context, snap) {
        if (snap.hasError) {
          if (!_errorLogged) {
            _errorLogged = true;
            _logStreamError('groups_list', 'groups_stream', snap.error!);
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: ExGlassCard(child: Text('Could not load groups.\n${snap.error}', style: Ex.meta)),
          );
        }
        if (uid == null) {
          return const Padding(
            padding: EdgeInsets.only(bottom: 22),
            child: ExGlassCard(
              child: Text('Sign in to see communities you belong to.', style: Ex.meta),
            ),
          );
        }
        final mine = (snap.data ?? []).where((g) => g.isMember(uid)).toList()
          ..sort((a, b) {
            final ta = a.lastActivityAt;
            final tb = b.lastActivityAt;
            if (ta != null && tb != null) return tb.compareTo(ta);
            if (ta != null) return -1;
            if (tb != null) return 1;
            return b.memberCount.compareTo(a.memberCount);
          });
        if (mine.isEmpty) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 22),
            child: ExGlassCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const ExEyebrow('Your communities', color: Ex.pink),
                  const SizedBox(height: 6),
                  const Text(
                    'Join a community on the Groups tab to see updates here.',
                    style: Ex.meta,
                  ),
                  const SizedBox(height: 10),
                  ExPill(
                    label: 'Browse groups',
                    height: 40,
                    kind: ExPillKind.outline,
                    onPressed: () => context.go('/groups'),
                  ),
                ],
              ),
            ),
          );
        }
        return _Masonry(
          children: [
            for (final g in mine.take(6)) _GroupTile(group: g),
          ],
        );
      },
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group});

  final FsGroup group;

  @override
  Widget build(BuildContext context) {
    final g = group;
    void open() => context.push('/groups/${g.id}');
    final meta = (g.lastActivitySnippet != null && g.lastActivitySnippet!.isNotEmpty)
        ? g.lastActivitySnippet!
        : '${g.memberCount} members · ${g.threadCount ?? 0} threads';
    return GestureDetector(
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: Ex.cardRadius,
              child: (g.imageUrl != null && g.imageUrl!.isNotEmpty)
                  ? CachedNetworkImage(
                      imageUrl: g.imageUrl!,
                      fit: BoxFit.cover,
                      placeholder: (_, __) => const _PictureSlot(icon: Icons.groups_rounded),
                      errorWidget: (_, __, ___) => const _PictureSlot(icon: Icons.groups_rounded),
                    )
                  : const _PictureSlot(icon: Icons.groups_rounded),
            ),
          ),
          _Caption(eyebrow: 'Group', eyebrowColor: Ex.pink, title: g.name, meta: meta),
        ],
      ),
    );
  }
}

/// An empty picture area — the design's `rgba(255,255,255,.06)` slot.
class _PictureSlot extends StatelessWidget {
  const _PictureSlot({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Ex.slot,
        child: Center(child: Icon(icon, size: 32, color: const Color(0x66FFFFFF))),
      );
}

/// Red date-chip shape from AppMain, used for the 48-hour NEW marker.
class _NewBadge extends StatelessWidget {
  const _NewBadge();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(color: Ex.red, borderRadius: BorderRadius.circular(14)),
        child: const Text(
          'NEW',
          style: TextStyle(fontFamily: 'Poppins', fontSize: 9, fontWeight: FontWeight.w700),
        ),
      );
}

// ---------------------------------------------------------------------------
// Helpers (unchanged)
// ---------------------------------------------------------------------------

bool _mortarPostIsNew(DateTime? createdAt) {
  if (createdAt == null) return false;
  return DateTime.now().difference(createdAt) < const Duration(hours: 48);
}

String? _firstImageUrl(MortarInfoPost p) {
  for (final m in p.media) {
    if (!m.isVideo) return m.url;
  }
  return null;
}

String _shortError(Object? e) {
  final s = e?.toString() ?? '';
  if (s.length <= 120) return s;
  return '${s.substring(0, 117)}…';
}

String _bodyPreview(String body, int maxChars) {
  final t = body.trim();
  if (t.isEmpty) return 'Tap to read';
  if (t.length <= maxChars) return t;
  return '${t.substring(0, maxChars).trim()}…';
}
