import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/app_event.dart';
import '../models/explore_job.dart';
import '../models/explore_skill_listing.dart';
import '../models/feed_post.dart';
import '../models/group_thread_firestore.dart';
import '../models/mortar_info_post.dart';
import '../services/app_event_repository.dart';
import '../services/explore_listings_repository.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../services/group_thread_repository.dart';
import '../services/mortar_info_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';
import '../utils/safe_launch_url.dart';
import '../widgets/expansion_shell.dart';
import '../widgets/mortar_info_feed_tile.dart' show mortarInfoRelativeTime;
import 'app_event_screen.dart' show formatAppEventOpensShort;

/// Square storefront for Mortar merch (opens in browser / in-app web view).
const _kMortarShopUrl = 'https://brick-walnut-hills.square.site/s/shop';

/// The Expansion home — redesign mockup `VIEWS.home`: search / messages
/// topbar, greeting over the EXPANSION wordmark with your avatar, the
/// horizontal feature strip, then "Latest activity" as a two-column masonry
/// of `.w-*` tiles.
///
/// Every tile is fed by the same streams the previous home used (MORTAR info,
/// latest job and skill, recent posts, your communities) plus the smart
/// matching and shop entries; the filter chips only choose which activity
/// tiles show.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

enum _Filter { all, jobs, skills, people, groups }

const _filterLabels = {
  _Filter.all: 'All',
  _Filter.jobs: 'Jobs',
  _Filter.skills: 'Skills',
  _Filter.people: 'People',
  _Filter.groups: 'Groups',
};

/// Latest value / error of one home stream.
class _Live<T> {
  T? data;
  Object? error;
  bool get loading => data == null && error == null;
}

class _HomeScreenState extends State<HomeScreen> {
  _Filter _filter = _Filter.all;

  // Streams are created and subscribed once so switching filters doesn't
  // resubscribe.
  final _groupsStream = GroupThreadRepository().watchGroups();
  final _postsStream = FeedPostsRepository().watchPosts(limit: 2);
  final _mortarStream = MortarInfoRepository().watchPublishedPosts(limit: 1);
  final _jobsStream = ExploreListingsRepository().watchJobs();
  final _skillsStream = ExploreListingsRepository().watchSkillListings();
  final _appEventsStream = AppEventRepository().watchPublishedEvents();

  /// The in-app event card: the soonest published event that hasn't ended.
  AppEvent? _appEvent;

  /// Flips the event card from locked to open when `opens_at` passes.
  Timer? _appEventFlip;

  final _groups = _Live<List<FsGroup>>();
  final _posts = _Live<List<FeedPost>>();
  final _mortar = _Live<List<MortarInfoPost>>();
  final _jobs = _Live<List<ExploreJob>>();
  final _skills = _Live<List<ExploreSkillListing>>();
  final _subs = <StreamSubscription<Object?>>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('home_screen_started', sourceScreen: 'home'));
    });
    _watch(_groupsStream, _groups, 'groups_list', 'groups_stream');
    _watch(_postsStream, _posts, 'recent_activity_posts', 'feed_posts');
    _watch(_mortarStream, _mortar, 'mortar_info_posts', 'mortar_info');
    _watch(_jobsStream, _jobs, 'explore_jobs_preview', 'explore_jobs');
    _watch(_skillsStream, _skills, 'explore_skills_preview', 'explore_skills');
    var appEventErrorLogged = false;
    _subs.add(
      _appEventsStream.listen(
        (events) {
          if (!mounted) return;
          AppEvent? next;
          for (final e in events) {
            if (e.phase != AppEventPhase.ended) {
              next = e;
              break;
            }
          }
          setState(() => _appEvent = next);
          _scheduleAppEventFlip();
        },
        onError: (Object e) {
          // No card rather than an error card: the event is an extra.
          if (!appEventErrorLogged) {
            appEventErrorLogged = true;
            _logStreamError('app_events', 'app_events', e);
          }
        },
      ),
    );
  }

  void _scheduleAppEventFlip() {
    _appEventFlip?.cancel();
    _appEventFlip = null;
    final at = _appEvent?.opensAt;
    if (at == null) return;
    final wait = at.difference(DateTime.now());
    // Browsers fire timeouts past ~24.8 days immediately, so far-off events
    // wait for a later rebuild (any stream update re-schedules this).
    if (wait.isNegative || wait > const Duration(days: 20)) return;
    _appEventFlip = Timer(wait + const Duration(milliseconds: 500), () {
      if (mounted) setState(() {});
    });
  }

  void _watch<T>(Stream<T> stream, _Live<T> slot, String key, String code) {
    var errorLogged = false;
    _subs.add(
      stream.listen(
        (v) {
          if (!mounted) return;
          setState(() {
            slot.data = v;
            slot.error = null;
          });
        },
        onError: (Object e) {
          if (!errorLogged) {
            errorLogged = true;
            _logStreamError(key, code, e);
          }
          if (!mounted) return;
          setState(() => slot.error = e);
        },
      ),
    );
  }

  @override
  void dispose() {
    _appEventFlip?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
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

  void _selectFilter(_Filter f) {
    unawaited(
      ExpansionAnalytics.log(
        'home_board_filter_selected',
        sourceScreen: 'home',
        extra: <String, Object?>{'filter': f.name},
      ),
    );
    setState(() => _filter = f);
  }

  bool _show(_Filter f) => _filter == _Filter.all || _filter == f;

  // -------------------------------------------------------------------------
  // Activity tiles
  // -------------------------------------------------------------------------

  List<Widget> _postTiles() {
    if (_posts.error != null) {
      return [_ErrorTile(kind: XrTileKind.post, message: 'Could not load posts.\n${_posts.error}')];
    }
    if (_posts.loading) return const [_LoadingTile(kind: XrTileKind.post)];
    final posts = _posts.data!;
    if (posts.isEmpty) return [_EmptyPostTile(onCreate: _createPost)];
    return [for (final p in posts) _PostTile(post: p)];
  }

  Widget _jobTile() {
    if (_jobs.error != null) {
      return _ErrorTile(kind: XrTileKind.job, message: 'Couldn’t load jobs.\n${_jobs.error}');
    }
    if (_jobs.loading) return const _LoadingTile(kind: XrTileKind.job);
    final list = _jobs.data!;
    return _JobTile(job: list.isNotEmpty ? list.first : null);
  }

  Widget _skillTile() {
    if (_skills.error != null) {
      return _ErrorTile(kind: XrTileKind.skill, message: 'Couldn’t load skills.\n${_skills.error}');
    }
    if (_skills.loading) return const _LoadingTile(kind: XrTileKind.skill);
    final list = _skills.data!;
    return _SkillTile(skill: list.isNotEmpty ? list.first : null);
  }

  List<Widget> _groupTiles() {
    if (_groups.error != null) {
      return [_ErrorTile(kind: XrTileKind.group, message: 'Could not load groups.\n${_groups.error}')];
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      return const [
        XrTile(
          kind: XrTileKind.group,
          child: Text('Sign in to see communities you belong to.', style: Xr.wMeta),
        ),
      ];
    }
    final mine = (_groups.data ?? []).where((g) => g.isMember(uid)).toList()
      ..sort((a, b) {
        final ta = a.lastActivityAt;
        final tb = b.lastActivityAt;
        if (ta != null && tb != null) return tb.compareTo(ta);
        if (ta != null) return -1;
        if (tb != null) return 1;
        return b.memberCount.compareTo(a.memberCount);
      });
    if (mine.isEmpty) return const [_EmptyGroupsTile()];
    return [for (final g in mine.take(6)) _GroupTile(group: g)];
  }

  @override
  Widget build(BuildContext context) {
    // Posts only show under "All" (as before); matching only under "People"
    // (under "All" it is the first feature card).
    final posts = _filter == _Filter.all ? _postTiles() : const <Widget>[];
    final groups = _show(_Filter.groups) ? _groupTiles() : const <Widget>[];
    final tiles = <Widget>[
      if (_filter == _Filter.people) _MatchTile(onRun: () => context.push('/matching')),
      if (posts.isNotEmpty) posts.first,
      if (_show(_Filter.jobs)) _jobTile(),
      if (_show(_Filter.skills)) _skillTile(),
      if (groups.isNotEmpty) groups.first,
      ...posts.skip(1),
      ...groups.skip(1),
    ];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _TopBar(
                      onSearch: () => context.go('/explore'),
                      onInbox: () => context.go('/commons/messages'),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _MortarverseLink(
                        onTap: () {
                          unawaited(
                            ExpansionAnalytics.log('expansion_exit_to_mortarverse_clicked', sourceScreen: 'main_shell'),
                          );
                          context.go('/mortarverse');
                        },
                      ),
                    ),
                    _Greeting(onProfile: () => context.go('/commons/profile')),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: XrHScroll(
                children: [
                  if (_appEvent != null)
                    _AppEventFeature(
                      event: _appEvent!,
                      onTap: () => context.push('/live/${_appEvent!.id}'),
                    ),
                  _ForYouFeature(onTap: () => context.push('/matching')),
                  _MortarFeature(live: _mortar, onTap: () => context.push('/mortar-feed')),
                  _ShopFeature(onTap: _openShop),
                ],
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, Xr.tabClearance),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    XrSection(
                      'Latest activity',
                      hint: 'All posts →',
                      onHint: () => context.push('/posts'),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: XrTags(
                        children: [
                          for (final f in _Filter.values)
                            Semantics(
                              button: true,
                              selected: f == _filter,
                              child: XrTag(
                                _filterLabels[f]!,
                                on: f == _filter,
                                onTap: () => _selectFilter(f),
                              ),
                            ),
                        ],
                      ),
                    ),
                    XrMasonry(children: tiles),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Header
// ---------------------------------------------------------------------------

/// `.topbar` — search pill, messages, and the tour replay in the bell's slot.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.onSearch, required this.onInbox});

  final VoidCallback onSearch;
  final VoidCallback onInbox;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              label: 'Search',
              child: XrSearchField(hint: 'Search people, skills, jobs', onTap: onSearch),
            ),
          ),
          const SizedBox(width: 10),
          XrIconButton(icon: 'msg', tooltip: 'Messages', onTap: onInbox),
          const SizedBox(width: 10),
          // Kept from the old header: the only standing way to replay the
          // coach-mark tour.
          const _HelpButton(),
        ],
      ),
    );
  }
}

/// `.icon-btn` surface with a "?" glyph (the icon set has no help icon).
class _HelpButton extends StatelessWidget {
  const _HelpButton();

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(14);
    return Tooltip(
      message: 'How the Networking Hall works',
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(gradient: Xr.chip, borderRadius: r, border: Border.all(color: Xr.chipBorder)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: ExpansionShell.replayTour,
            child: const Center(
              child: Text(
                '?',
                style: TextStyle(fontFamily: Xr.font, fontSize: 16, fontWeight: FontWeight.w500, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "‹ MORTARVERSE" — the way back out of Expansion.
class _MortarverseLink extends StatelessWidget {
  const _MortarverseLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Back to the MORTARVERSE',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          height: 32,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const XrIcon('back', size: 14, color: Xr.muted),
              const SizedBox(width: 4),
              Text('MORTARVERSE', style: Xr.wLabel.copyWith(color: Xr.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Greeting eyebrow over the wordmark, with your avatar on the right.
class _Greeting extends StatefulWidget {
  const _Greeting({required this.onProfile});

  final VoidCallback onProfile;

  static String _timeOfDay() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  State<_Greeting> createState() => _GreetingState();
}

class _GreetingState extends State<_Greeting> {
  /// The profile doc is the source of truth for the name and photo: only
  /// accounts made with the current sign-up have an Auth display name.
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _doc;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) _doc = UserProfileRepository().watchUserDoc(uid);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _doc,
      builder: (context, snap) => _build(context, snap.data?.data()),
    );
  }

  Widget _build(BuildContext context, Map<String, dynamic>? d) {
    final user = FirebaseAuth.instance.currentUser;
    String s(Object? v) => v is String ? v.trim() : '';
    final docFirst = s(d?['first_name']);
    final docName = '$docFirst ${s(d?['last_name'])}'.trim();
    final display = docName.isNotEmpty ? docName : (user?.displayName?.trim() ?? '');
    final first = docFirst.isNotEmpty
        ? docFirst
        : (display.isEmpty ? '' : display.split(RegExp(r'\s+')).first);
    final greeting = first.isEmpty ? '${_Greeting._timeOfDay()} //' : '${_Greeting._timeOfDay()}, $first //';
    final avatarName = display.isNotEmpty ? display : (user?.email ?? '');
    final photo = s(d?['photo_url']).isNotEmpty ? s(d?['photo_url']) : user?.photoURL;
    final onProfile = widget.onProfile;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                XrEyebrow(greeting),
                const SizedBox(height: 8),
                const Text('EXPANSION', style: Xr.wordmark),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Your profile',
            child: InkWell(
              onTap: onProfile,
              customBorder: const CircleBorder(),
              child: XrAvatar(
                photoUrl: photo,
                name: avatarName,
                seed: user?.uid,
                size: XrAvatarSize.sm,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Feature strip (`.feat`)
// ---------------------------------------------------------------------------

/// `radial-gradient(120% 100% at 90% 0%, rgba(228,26,40,.75), rgba(30,6,8,.9) 70%)`
const _forYouBg = RadialGradient(
  center: Alignment(.8, -1),
  radius: 1.2,
  colors: [Color(0xBFE41A28), Color(0xE61E0608)],
  stops: [0, .7],
);

/// The next in-app event (livestream + speed networking) → `/live/<id>`.
/// Locked (glass, lock icon, opening time) until `opens_at`; then "Live now"
/// while streaming or in breakouts, "Join" while waiting to start.
class _AppEventFeature extends StatelessWidget {
  const _AppEventFeature({required this.event, required this.onTap});

  final AppEvent event;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final open = event.isOpen(DateTime.now());
    final opensAt = event.opensAt;
    final Widget footer;
    if (!open) {
      footer = XrTag(
        opensAt != null ? 'Opens ${formatAppEventOpensShort(opensAt)}' : 'Opening soon',
        icon: 'lock',
        compact: true,
      );
    } else if (event.phase == AppEventPhase.waiting) {
      footer = XrPill(label: 'Join', small: true, kind: XrPillKind.white, onPressed: onTap);
    } else {
      footer = XrTag(
        'Live now',
        on: true,
        compact: true,
        leading: Container(
          width: 6,
          height: 6,
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: Xr.alert,
            boxShadow: [BoxShadow(color: Xr.alert, blurRadius: 8)],
          ),
        ),
      );
    }
    return Semantics(
      button: true,
      label: open ? '${event.title}, in-app event' : '${event.title}, in-app event, locked',
      child: XrFeatureCard(
        kicker: 'In-app event',
        kickerIcon: open ? 'bolt' : 'lock',
        title: event.title,
        background: open ? _forYouBg : Xr.chip,
        footer: Align(alignment: Alignment.centerLeft, child: footer),
        onTap: onTap,
      ),
    );
  }
}

class _ForYouFeature extends StatelessWidget {
  const _ForYouFeature({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return XrFeatureCard(
      kicker: 'For You · Smart matching',
      kickerIcon: 'spark',
      title: 'Meet members who need what you offer',
      background: _forYouBg,
      onTap: onTap,
    );
  }
}

/// The latest MORTAR HQ announcement → the MORTAR feed.
class _MortarFeature extends StatelessWidget {
  const _MortarFeature({required this.live, required this.onTap});

  final _Live<List<MortarInfoPost>> live;
  final VoidCallback onTap;

  static final _bg = Xr.linear(150, const [Color(0x8CE6DBB4), Color(0xF2120D08)]);

  @override
  Widget build(BuildContext context) {
    if (live.error != null) {
      return XrFeatureCard(
        kicker: 'From MORTAR',
        title: 'Could not load updates.\n${_shortError(live.error)}',
        background: _bg,
        onTap: onTap,
      );
    }
    if (live.loading) {
      return XrFeatureCard(kicker: 'From MORTAR', title: 'MORTAR HQ', background: _bg, onTap: onTap);
    }
    final posts = live.data!;
    if (posts.isEmpty) {
      return XrFeatureCard(
        kicker: 'From MORTAR',
        title: 'News, newsletters, and media from the team will land here.',
        background: _bg,
        onTap: onTap,
      );
    }
    final latest = posts.first;
    final headline = latest.title.trim().isNotEmpty ? latest.title.trim() : _bodyPreview(latest.body, 72);
    final kicker = <String>[
      if (_mortarPostIsNew(latest.createdAt)) 'New',
      'From MORTAR',
      mortarInfoRelativeTime(latest.createdAt),
      if (latest.hasNewsletterLink) 'Newsletter',
      if (latest.media.isNotEmpty)
        latest.media.length == 1
            ? (latest.media.first.isVideo ? 'Video' : 'Photo')
            : '${latest.media.length} media',
    ].where((s) => s.isNotEmpty).join(' · ');
    return XrFeatureCard(
      kicker: kicker,
      kickerIcon: 'mega',
      title: headline,
      background: _bg,
      imageUrl: _firstImageUrl(latest),
      onTap: onTap,
    );
  }
}

class _ShopFeature extends StatelessWidget {
  const _ShopFeature({required this.onTap});

  final VoidCallback onTap;

  /// The mockup's third card: `linear-gradient(150deg, …)` with the teal swapped for copper (no blue).
  static final _bg = Xr.linear(150, const [Color(0x99C27A4A), Color(0xF21E0C05)]);

  @override
  Widget build(BuildContext context) {
    return XrFeatureCard(
      kicker: 'Merch · MORTAR Shop',
      kickerIcon: 'bag',
      title: 'Rep the crew',
      background: _bg,
      onTap: onTap,
    );
  }
}

// ---------------------------------------------------------------------------
// Activity tiles (`.w-*`)
// ---------------------------------------------------------------------------

class _LoadingTile extends StatelessWidget {
  const _LoadingTile({required this.kind});

  final XrTileKind kind;

  @override
  Widget build(BuildContext context) =>
      XrTile(kind: kind, child: const XrLoading(padding: EdgeInsets.symmetric(vertical: 16)));
}

class _ErrorTile extends StatelessWidget {
  const _ErrorTile({required this.kind, required this.message});

  final XrTileKind kind;
  final String message;

  @override
  Widget build(BuildContext context) => XrTile(
        kind: kind,
        child: Text(message, style: Xr.wMeta, maxLines: 6, overflow: TextOverflow.ellipsis),
      );
}

/// `.w-match` — the smart matching entry (People filter).
class _MatchTile extends StatelessWidget {
  const _MatchTile({required this.onRun});

  final VoidCallback onRun;

  @override
  Widget build(BuildContext context) {
    return XrTile(
      kind: XrTileKind.match,
      onTap: onRun,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Smart matching', icon: 'spark', color: Xr.accentText),
          const Text('Discover new opportunities', style: Xr.wTitle),
          const SizedBox(height: 6),
          const Text('Meet members who need what you offer.', style: Xr.wMeta),
          const SizedBox(height: 12),
          XrPill(label: 'Run smart matching', small: true, kind: XrPillKind.white, onPressed: onRun),
        ],
      ),
    );
  }
}

/// `.w-post` — a recent feed post.
class _PostTile extends StatelessWidget {
  const _PostTile({required this.post});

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

    final title = post.postTitle.trim();
    final details = post.postDetails.trim();
    final text = details.isNotEmpty ? details : title;
    final img = post.imageUrl?.trim() ?? '';
    final category = post.postCategory.trim();
    return XrTile(
      kind: XrTileKind.post,
      padded: false,
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (img.isNotEmpty)
            SizedBox(
              height: 120,
              child: CachedNetworkImage(
                imageUrl: img,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => const ColoredBox(color: Color(0x0FFFFFFF)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: XrTileLabel(
                    '${post.authorName} · post',
                    color: const Color(0xB3FFFFFF),
                    leading: XrAvatar(name: post.authorName, seed: post.authorId, size: XrAvatarSize.xs),
                  ),
                ),
                if (title.isNotEmpty && details.isNotEmpty) ...[
                  Text(title, style: Xr.wTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                ],
                Text(
                  text.isEmpty ? 'Tap to read' : text,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: Xr.wTitle.copyWith(fontWeight: FontWeight.w500, fontSize: 12.5),
                ),
                if (category.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(category, style: Xr.wMeta),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyPostTile extends StatelessWidget {
  const _EmptyPostTile({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return XrTile(
      kind: XrTileKind.post,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Recent activity', color: Color(0xB3FFFFFF)),
          const Text('Be the first', style: Xr.wTitle),
          const SizedBox(height: 6),
          const Text('No posts yet. Share an update with a photo or note.', style: Xr.wMeta),
          const SizedBox(height: 12),
          XrPill(label: 'Create post', small: true, kind: XrPillKind.white, onPressed: onCreate),
        ],
      ),
    );
  }
}

/// `.w-job` — the latest job.
class _JobTile extends StatelessWidget {
  const _JobTile({required this.job});

  final ExploreJob? job;

  @override
  Widget build(BuildContext context) {
    void open() => context.go('/explore?filter=jobs');
    final j = job;
    final who = (j?.company?.trim().isNotEmpty ?? false)
        ? j!.company!.trim()
        : (j?.authorName?.trim().isNotEmpty ?? false)
            ? j!.authorName!.trim()
            : '';
    final line1 = [
      if (who.isNotEmpty) who,
      if (j?.location?.trim().isNotEmpty ?? false) j!.location!.trim(),
    ].join(' · ');
    final line2 = j == null
        ? 'Open Explore to post a job.'
        : [
            if (j.skillsSeeking.isNotEmpty) j.skillsSeeking.join(' · '),
            if (j.industry != null && j.industry!.isNotEmpty) j.industry!,
          ].join(' · ');
    final meta = [line1, line2].where((s) => s.isNotEmpty).join('\n');
    return XrTile(
      kind: XrTileKind.job,
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Job', icon: 'brief'),
          Text(j?.title ?? 'No jobs yet', style: Xr.wTitle, maxLines: 3, overflow: TextOverflow.ellipsis),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              meta,
              style: Xr.wMeta.copyWith(color: const Color(0xBFFFFFFF)),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: 12),
          XrPill(label: 'See jobs', small: true, kind: XrPillKind.white, onPressed: open),
        ],
      ),
    );
  }
}

/// `.w-skill` — the latest skill listing.
class _SkillTile extends StatelessWidget {
  const _SkillTile({required this.skill});

  final ExploreSkillListing? skill;

  @override
  Widget build(BuildContext context) {
    void open() => context.go('/explore?filter=skills');
    final s = skill;
    final offers = s == null ? '' : s.skillsOffering.join(' · ');
    final where = s == null
        ? ''
        : [
            if (s.industry != null && s.industry!.isNotEmpty) s.industry!,
            if (s.location != null && s.location!.isNotEmpty) s.location!,
          ].join(' · ');
    final meta = s == null ? 'Open Explore to offer a skill.' : [offers, where].where((t) => t.isNotEmpty).join('\n');
    final author = s?.authorName?.trim() ?? '';
    return XrTile(
      kind: XrTileKind.skill,
      onTap: open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Skill', icon: 'swap', color: Xr.tealText),
          Text(s?.title ?? 'Offer a skill', style: Xr.wTitle, maxLines: 3, overflow: TextOverflow.ellipsis),
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(meta, style: Xr.wMeta, maxLines: 4, overflow: TextOverflow.ellipsis),
          ],
          if (author.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                XrAvatar(name: author, seed: s!.authorId, size: XrAvatarSize.xs),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(author, style: Xr.wMeta, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// `.w-group` — one of your communities.
class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group});

  final FsGroup group;

  @override
  Widget build(BuildContext context) {
    final g = group;
    final meta = (g.lastActivitySnippet != null && g.lastActivitySnippet!.isNotEmpty)
        ? g.lastActivitySnippet!
        : '${g.memberCount} members · ${g.threadCount ?? 0} threads';
    return XrTile(
      kind: XrTileKind.group,
      onTap: () => context.push('/groups/${g.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Group', icon: 'users', color: Color(0xB3FFFFFF)),
          Text(g.name, style: Xr.wTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 6),
          Text(meta, style: Xr.wMeta, maxLines: 3, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

class _EmptyGroupsTile extends StatelessWidget {
  const _EmptyGroupsTile();

  @override
  Widget build(BuildContext context) {
    return XrTile(
      kind: XrTileKind.group,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XrTileLabel('Your communities', icon: 'users', color: Color(0xB3FFFFFF)),
          const Text('Join a community on the Groups tab to see updates here.', style: Xr.wMeta),
          const SizedBox(height: 12),
          XrPill(label: 'Browse groups', small: true, kind: XrPillKind.ghost, onPressed: () => context.go('/groups')),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Helpers (unchanged)
// ---------------------------------------------------------------------------

/// Logs a home stream error once per stream — same event and keys as before.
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
