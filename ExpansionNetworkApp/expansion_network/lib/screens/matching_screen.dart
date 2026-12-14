import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/expansion_match.dart';
import '../profile/profile_utils.dart';
import '../services/expansion_matching_repository.dart';
import '../services/expansion_session_service.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../widgets/user_profile_modal.dart';

/// Smart Matching — runs **`runExpansionUserMatching`** and lists
/// `users/{uid}/expansion_matches`.
///
/// Claude Design "Current app style" › AppMatches.dc.html: the top match is
/// the pink feature card, the rest are hairline rows with a pink score.
class MatchingScreen extends StatefulWidget {
  const MatchingScreen({super.key});

  @override
  State<MatchingScreen> createState() => _MatchingScreenState();
}

class _MatchingScreenState extends State<MatchingScreen> {
  final _matchingRepo = ExpansionMatchingRepository();
  final _users = UserProfileRepository();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('matching_screen_started', sourceScreen: 'matching'));
    });
  }

  Future<void> _runMatching() async {
    if (_busy) return;
    unawaited(ExpansionAnalytics.log('matching_start_clicked', sourceScreen: 'matching'));
    setState(() => _busy = true);
    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Material(
              color: Colors.black,
              borderRadius: Ex.cardRadius,
              child: const ExGlassCard(
                padding: EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: CircularProgressIndicator(strokeWidth: 3, color: Ex.red),
                    ),
                    SizedBox(height: 20),
                    Text('Finding your matches…', style: Ex.cardTitle, textAlign: TextAlign.center),
                    SizedBox(height: 8),
                    Text(
                      'We compare skills, goals, and a bit of context across eligible members.',
                      textAlign: TextAlign.center,
                      style: Ex.meta,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    try {
      await ExpansionAnalytics.log('matching_callable_started', sourceScreen: 'matching');
      final data = await _matchingRepo.runSelfMatching();
      await ExpansionAnalytics.log(
        'matching_callable_succeeded',
        sourceScreen: 'matching',
        extra: <String, Object?>{
          'match_documents_written': data['matchDocumentsWritten'],
        },
      );
      final written = data['matchDocumentsWritten'];
      if (mounted && written is num && written == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No strong matches right now — try again after updating your profile.')),
        );
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'matching_callable_failed',
          sourceScreen: 'matching',
          extra: ExpansionAnalytics.errorExtras(e, code: 'runExpansionUserMatching'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(userMessageForFirebaseCallableError(e))),
        );
      }
    } finally {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() => _busy = false);
      }
    }
  }

  Widget _header(BuildContext context, String lede) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ExBackButton(onTap: () => context.pop()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Smart Matching', style: Ex.screenTitle),
              const SizedBox(height: 8),
              Text(lede, style: Ex.meta),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            const ExRedPlanet(),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(context, 'Sign in to run matching and see your matches.'),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: StreamBuilder<List<ExpansionMatch>>(
              stream: _matchingRepo.watchMatches(user.uid),
              builder: (context, snap) {
                final matches = snap.data ?? [];
                final loadingStream = snap.connectionState == ConnectionState.waiting && !snap.hasData;
                final me = FirebaseAuth.instance.currentUser?.uid;

                return CustomScrollView(
                  slivers: [
                    SliverToBoxAdapter(
                      child: _header(
                        context,
                        'Profile-based suggestions from skills, goals, and light context',
                      ),
                    ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(20, 18, 20, 30 + bottomInset),
                      sliver: SliverList(
                        delegate: SliverChildListDelegate([
                          ExPill(
                            label: _busy ? 'Starting…' : 'Start matching',
                            busy: _busy,
                            onPressed: _busy ? null : _runMatching,
                          ),
                          if (loadingStream)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 24),
                              child: Center(child: CircularProgressIndicator(color: Ex.red)),
                            ),
                          if (!loadingStream && matches.isEmpty) ...[
                            const SizedBox(height: 14),
                            const ExGlassCard(
                              padding: EdgeInsets.all(16),
                              child: Text(
                                'No saved matches yet. Tap Start matching to load your list (a loading card appears while the server runs).',
                                style: Ex.meta,
                              ),
                            ),
                          ],
                          if (matches.isNotEmpty) ...[
                            const SizedBox(height: 22),
                            ExEyebrow('Your matches (${matches.length})'),
                            const SizedBox(height: 12),
                            for (var i = 0; i < matches.length; i++)
                              Padding(
                                padding: EdgeInsets.only(bottom: i == 0 ? 14 : 0),
                                child: _ExpansionMatchCard(
                                  match: matches[i],
                                  featured: i == 0,
                                  canMessage: me != null && me != matches[i].matchedUserId,
                                  users: _users,
                                  onOpenProfile: () {
                                    unawaited(
                                      ExpansionAnalytics.log(
                                        'matching_match_profile_opened',
                                        entityId: matches[i].matchedUserId,
                                        sourceScreen: 'matching',
                                      ),
                                    );
                                    showUserProfileModal(context, userId: matches[i].matchedUserId);
                                  },
                                  onMessage: () {
                                    unawaited(
                                      ExpansionAnalytics.log(
                                        'matching_match_message_clicked',
                                        entityId: matches[i].matchedUserId,
                                        sourceScreen: 'matching',
                                        attachmentType: 'dm',
                                      ),
                                    );
                                    context.push('/messages/direct/${matches[i].matchedUserId}');
                                  },
                                ),
                              ),
                            const SizedBox(height: 20),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: const ExTexture.blue(height: 56),
                            ),
                          ],
                          const SizedBox(height: 28),
                          const ExGlassCard(
                            padding: EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ExEyebrow('People worth meeting'),
                                SizedBox(height: 8),
                                Text(
                                  'We score complementary skills and goals (and a small context boost) so you can grow your network with intent—not generic “AI” guesses.',
                                  style: Ex.meta,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          ExGlassCard(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const ExEyebrow('How it works'),
                                const SizedBox(height: 14),
                                _howRow(
                                  Icons.swap_horiz,
                                  'Skill exchange',
                                  'Your desired skills are compared to others’ confident skills (and the reverse), with a bonus when both sides overlap.',
                                ),
                                _howRow(
                                  Icons.flag_outlined,
                                  'Goals',
                                  'Business and growth goals are paired when they complement each other (for example, learning ↔ teaching or sell ↔ buy).',
                                ),
                                _howRow(
                                  Icons.place_outlined,
                                  'Light context',
                                  'Same city or tribe can nudge the score slightly; most of the match is skills and goals.',
                                ),
                                _howRow(
                                  Icons.refresh,
                                  'Refresh anytime',
                                  'Tap Start matching to recompute your top suggestions. Existing DMs and dismissed users are excluded server-side.',
                                  last: true,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Run matching periodically as new members join and your profile evolves.',
                            textAlign: TextAlign.center,
                            style: Ex.meta,
                          ),
                        ]),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _howRow(IconData icon, String title, String subtitle, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Ex.gold, size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Ex.cardTitle.copyWith(fontSize: 13)),
                const SizedBox(height: 3),
                Text(subtitle, style: Ex.meta),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Profile bits the match card reads from `users/{uid}`.
class _MatchPerson {
  const _MatchPerson({
    required this.name,
    required this.photoUrl,
    required this.initials,
    required this.subtitle,
  });

  final String name;
  final String? photoUrl;
  final String initials;

  /// Profession · tribe/industry · city, state.
  final String subtitle;

  static _MatchPerson from(AsyncSnapshot<Map<String, dynamic>?> snap) {
    final d = snap.data;
    final name = d != null
        ? profileDisplayName(d)
        : (snap.connectionState == ConnectionState.waiting ? '…' : 'Member');
    final photoUrl = d != null ? profileString(d['photo_url']) : null;
    final initials = d != null ? profileInitials(d) : '?';
    final profession = d != null ? profileString(d['profession']) : null;
    final tribeLine = d != null ? (profileString(d['tribe']) ?? profileString(d['industry'])) : null;
    final city = d != null ? profileString(d['city']) : null;
    final state = d != null ? profileString(d['state']) : null;
    final loc = [city, state].whereType<String>().where((s) => s.isNotEmpty).join(', ');
    final subtitle = [profession, tribeLine, loc.isEmpty ? null : loc].whereType<String>().join(' · ');
    return _MatchPerson(name: name, photoUrl: photoUrl, initials: initials, subtitle: subtitle);
  }
}

class _ExpansionMatchCard extends StatelessWidget {
  const _ExpansionMatchCard({
    required this.match,
    required this.featured,
    required this.canMessage,
    required this.users,
    required this.onOpenProfile,
    required this.onMessage,
  });

  final ExpansionMatch match;
  final bool featured;
  final bool canMessage;
  final UserProfileRepository users;
  final VoidCallback onOpenProfile;
  final VoidCallback onMessage;

  static const _f = Cosmic.fontFamily;

  /// "Why you matched" — the same lines [ExpansionMatch.whyLines] builds, with
  /// the two skill lines lifted out into the design's NEEDS / OFFERS pair.
  List<String> get _otherWhyLines {
    final lines = <String>[];
    for (final g in match.goalMatches) {
      if (lines.length >= 5) break;
      lines.add(g);
    }
    if (match.mutualSkillBonus > 0) lines.add('Mutual skill overlap boost applied');
    if (match.sameCity) lines.add('Same city');
    if (match.sameIndustry) lines.add('Same tribe');
    return lines;
  }

  /// They need = what they could learn from you; they offer = what you could
  /// strengthen from them.
  String? get _needs => match.bNeedsFromA.isEmpty ? null : match.bNeedsFromA.take(4).join(', ');
  String? get _offers => match.aNeedsFromB.isEmpty ? null : match.aNeedsFromB.take(4).join(', ');

  Widget _avatar(_MatchPerson p, double size, {required Color bg, required Color fg}) {
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: bg,
      backgroundImage: p.photoUrl != null ? CachedNetworkImageProvider(p.photoUrl!) : null,
      child: p.photoUrl == null
          ? Text(
              p.initials,
              style: TextStyle(fontFamily: _f, fontSize: size * 0.28, fontWeight: FontWeight.w600, color: fg),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: users.getUserDoc(match.matchedUserId),
      builder: (context, snap) {
        final p = _MatchPerson.from(snap);
        return featured ? _featured(p) : _row(p);
      },
    );
  }

  /// The pink feature card: photo, big score, name, then a black panel with
  /// NEEDS / OFFERS and the Say hi pill.
  Widget _featured(_MatchPerson p) {
    final other = _otherWhyLines;
    final needs = _needs;
    final offers = _offers;
    final hasGrid = needs != null || offers != null;
    final fallback = !hasGrid && other.isEmpty;
    const label = TextStyle(fontFamily: _f, fontSize: 10, fontWeight: FontWeight.w700, color: Ex.muted);
    const value = TextStyle(fontFamily: _f, fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white);

    return Material(
      color: Ex.pink,
      borderRadius: Ex.cardRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpenProfile,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  _avatar(p, 76, bg: const Color(0xFF7A1A20), fg: const Color(0xFFFFD0D4)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${match.score}%',
                          style: const TextStyle(
                            fontFamily: _f,
                            fontSize: 23,
                            height: 1.15,
                            fontWeight: FontWeight.w600,
                            color: Colors.black,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: _f,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: Colors.black,
                          ),
                        ),
                        if (p.subtitle.isNotEmpty)
                          Text(
                            p.subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: _f,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: Colors.black,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Container(
              color: Colors.black,
              padding: EdgeInsets.fromLTRB(16, 12, 16, canMessage ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasGrid)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: needs == null
                              ? const SizedBox.shrink()
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('NEEDS', style: label),
                                    const SizedBox(height: 2),
                                    Text(needs, style: value),
                                  ],
                                ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: offers == null
                              ? const SizedBox.shrink()
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('OFFERS', style: label),
                                    const SizedBox(height: 2),
                                    Text(offers, style: value),
                                  ],
                                ),
                        ),
                      ],
                    ),
                  if (other.isNotEmpty || fallback) ...[
                    if (hasGrid) const SizedBox(height: 10),
                    Text(
                      fallback ? match.whyLines.first : other.join(' · '),
                      style: Ex.meta,
                    ),
                  ],
                  if (canMessage) ...[
                    const SizedBox(height: 12),
                    ExPill(label: 'Say hi', height: 44, onPressed: onMessage),
                    const SizedBox(height: 16),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Hairline row: 56px avatar, name, meta lines, pink score.
  Widget _row(_MatchPerson p) {
    final needs = _needs;
    final offers = _offers;
    final skillLine = [
      if (needs != null) 'Needs $needs',
      if (offers != null) 'Offers $offers',
    ].join(' · ');
    final other = _otherWhyLines;
    final why = [
      if (skillLine.isNotEmpty) skillLine,
      ...other,
    ];
    if (why.isEmpty) why.add(match.whyLines.first);

    return InkWell(
      onTap: onOpenProfile,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Ex.rule)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _avatar(p, 56, bg: Ex.slot, fg: Colors.white),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: _f,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  if (p.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(p.subtitle, style: Ex.meta, maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 2),
                  Text(why.join(' · '), style: Ex.meta),
                  if (canMessage) ...[
                    const SizedBox(height: 10),
                    ExPill(label: 'Say hi', height: 40, expand: false, onPressed: onMessage),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              '${match.score}%',
              style: const TextStyle(
                fontFamily: _f,
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Ex.pink,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
