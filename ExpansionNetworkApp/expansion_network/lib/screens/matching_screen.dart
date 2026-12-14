import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/expansion_match.dart';
import '../profile/profile_utils.dart';
import '../services/expansion_matching_repository.dart';
import '../services/expansion_session_service.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import '../widgets/user_profile_modal.dart';

/// Smart Matching ("For You") — runs **`runExpansionUserMatching`** and lists
/// `users/{uid}/expansion_matches`.
///
/// Expansion redesign mockup › `VIEWS.foryou` (grid of match cards) and
/// `VIEWS.match` (the pushed match detail).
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
      barrierColor: const Color(0x8C000000),
      builder: (dialogContext) => const PopScope(
        canPop: false,
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Material(
              type: MaterialType.transparency,
              child: XrPanel(
                glow: true,
                padding: EdgeInsets.symmetric(horizontal: 28, vertical: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    XrLoading(padding: EdgeInsets.only(bottom: 16)),
                    Text('Finding your matches…', style: Xr.h2, textAlign: TextAlign.center),
                    SizedBox(height: 8),
                    Text(
                      'We compare skills, goals, and a bit of context across eligible members.',
                      textAlign: TextAlign.center,
                      style: Xr.bodyText,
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

  void _openMatch(ExpansionMatch m, {required bool canMessage}) {
    unawaited(
      ExpansionAnalytics.log(
        'matching_match_profile_opened',
        entityId: m.matchedUserId,
        sourceScreen: 'matching',
      ),
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _MatchDetailPage(
          match: m,
          users: _users,
          canMessage: canMessage,
          onMessage: () => _messageMatch(m),
        ),
      ),
    );
  }

  void _messageMatch(ExpansionMatch m) {
    unawaited(
      ExpansionAnalytics.log(
        'matching_match_message_clicked',
        entityId: m.matchedUserId,
        sourceScreen: 'matching',
        attachmentType: 'dm',
      ),
    );
    context.push('/messages/direct/${m.matchedUserId}');
  }

  Widget _backBar(BuildContext context, {bool withAction = true}) {
    return XrBackBar(
      title: 'For You',
      onBack: () => context.pop(),
      trailing: withAction
          ? XrIconButton(
              icon: 'spark',
              tooltip: _busy ? 'Finding matches…' : 'Refresh my matches',
              onTap: _busy ? null : _runMatching,
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return XrPage(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          children: [
            _backBar(context, withAction: false),
            const XrEmpty('Sign in to run matching and see your matches.'),
          ],
        ),
      );
    }

    return XrPage(
      child: StreamBuilder<List<ExpansionMatch>>(
        stream: _matchingRepo.watchMatches(user.uid),
        builder: (context, snap) {
          final matches = snap.data ?? [];
          final loadingStream = snap.connectionState == ConnectionState.waiting && !snap.hasData;
          final me = FirebaseAuth.instance.currentUser?.uid;
          DateTime? updated;
          for (final m in matches) {
            final u = m.updatedAt;
            if (u != null && (updated == null || u.isAfter(updated))) updated = u;
          }
          final n = matches.length;
          final headline = n == 0
              ? 'Find members who fit what you offer and what you need'
              : '$n ${n == 1 ? 'member fits' : 'members fit'} what you offer and what you need';

          return ListView(
            padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40 + MediaQuery.paddingOf(context).bottom),
            children: [
              _backBar(context),
              XrPanel(
                glow: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    XrEyebrow(
                      updated == null ? 'Smart matching' : 'Smart matching · updated ${formatRelativeTime(updated).toLowerCase()}',
                      dot: true,
                    ),
                    const SizedBox(height: 10),
                    Text(headline, style: Xr.h2),
                    const SizedBox(height: 8),
                    const Text('Based on your skills, your goals, your city and your tribe.', style: Xr.bodyText),
                  ],
                ),
              ),
              if (loadingStream) const XrLoading(),
              if (!loadingStream && matches.isEmpty)
                XrEmpty(
                  'No saved matches yet. Run matching to load your list — it takes a moment while the server compares profiles.',
                  action: XrPill(
                    label: _busy ? 'Finding matches…' : 'Find my matches',
                    icon: 'spark',
                    busy: _busy,
                    onPressed: _busy ? null : _runMatching,
                  ),
                ),
              if (matches.isNotEmpty) ...[
                const SizedBox(height: 14),
                for (var i = 0; i < matches.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var j = i; j < i + 2; j++) ...[
                            if (j > i) const SizedBox(width: 10),
                            Expanded(
                              child: j < matches.length
                                  ? _MatchCard(
                                      match: matches[j],
                                      users: _users,
                                      canMessage: me != null && me != matches[j].matchedUserId,
                                      onOpen: () => _openMatch(
                                        matches[j],
                                        canMessage: me != null && me != matches[j].matchedUserId,
                                      ),
                                      onMessage: () => _messageMatch(matches[j]),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
              const XrSection('How it works'),
              const XrInfoCard(
                rows: [
                  XrInfoRow(
                    icon: 'swap',
                    title: 'Skill exchange',
                    subtitle: 'Your desired skills are compared to others’ confident skills (and the reverse), with a bonus when both sides overlap.',
                  ),
                  XrInfoRow(
                    icon: 'trend',
                    title: 'Goals',
                    subtitle: 'Business and growth goals are paired when they complement each other (for example, learning ↔ teaching or sell ↔ buy).',
                  ),
                  XrInfoRow(
                    icon: 'pin',
                    title: 'Light context',
                    subtitle: 'Same city or tribe can nudge the score slightly; most of the match is skills and goals.',
                  ),
                  XrInfoRow(
                    icon: 'spark',
                    title: 'Refresh anytime',
                    subtitle: 'Tap the spark to recompute your top suggestions. Existing DMs and dismissed users are excluded.',
                    last: true,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Profile bits the match card reads from `users/{uid}`.
class _MatchPerson {
  const _MatchPerson({
    required this.name,
    required this.firstName,
    required this.photoUrl,
    required this.subtitle,
    required this.profession,
    required this.company,
    required this.city,
    required this.location,
    required this.tribe,
    required this.skills,
    required this.wants,
  });

  final String name;
  final String firstName;
  final String? photoUrl;

  /// Profession · tribe/industry · city, state.
  final String subtitle;
  final String? profession;
  final String? company;
  final String? city;

  /// "City, State".
  final String location;
  final String? tribe;
  final List<String> skills;
  final List<String> wants;

  static _MatchPerson from(AsyncSnapshot<Map<String, dynamic>?> snap) {
    final d = snap.data;
    final name = d != null
        ? profileDisplayName(d)
        : (snap.connectionState == ConnectionState.waiting ? '…' : 'Member');
    final first = d != null ? (profileString(d['first_name']) ?? profileString(d['firstName'])) : null;
    final photoUrl = d != null ? profileString(d['photo_url']) : null;
    final profession = d != null ? profileString(d['profession']) : null;
    final company = d != null ? profileString(d['company_name']) : null;
    final tribeLine = d != null ? (profileString(d['tribe']) ?? profileString(d['industry'])) : null;
    final city = d != null ? profileString(d['city']) : null;
    final state = d != null ? profileString(d['state']) : null;
    final loc = [city, state].whereType<String>().where((s) => s.isNotEmpty).join(', ');
    final subtitle = [profession, tribeLine, loc.isEmpty ? null : loc].whereType<String>().join(' · ');
    return _MatchPerson(
      name: name,
      firstName: first ?? name.split(' ').first,
      photoUrl: photoUrl,
      subtitle: subtitle,
      profession: profession,
      company: company,
      city: city,
      location: loc,
      tribe: tribeLine,
      skills: d != null ? profileStringList(d['confident_skills']) : const [],
      wants: d != null ? profileStringList(d['desired_skills']) : const [],
    );
  }
}

/// `VIEWS.foryou` grid card — `.chip.center`: avatar, name, subtitle,
/// `% match` tag, two skill tags, block Message pill.
class _MatchCard extends StatelessWidget {
  const _MatchCard({
    required this.match,
    required this.users,
    required this.canMessage,
    required this.onOpen,
    required this.onMessage,
  });

  final ExpansionMatch match;
  final UserProfileRepository users;
  final bool canMessage;
  final VoidCallback onOpen;
  final VoidCallback onMessage;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: users.getUserDoc(match.matchedUserId),
      builder: (context, snap) {
        final p = _MatchPerson.from(snap);
        // The skills they can offer you first (what the match scored on), then
        // the rest of their confident skills.
        final skills = <String>[
          ...match.aNeedsFromB,
          ...p.skills.where((s) => !match.aNeedsFromB.contains(s)),
        ].take(2).toList();
        return XrChip(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          onTap: onOpen,
          child: Column(
            children: [
              XrAvatar(photoUrl: p.photoUrl, name: p.name, seed: match.matchedUserId),
              const SizedBox(height: 10),
              Text(
                p.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
              ),
              const SizedBox(height: 3),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 28),
                child: Text(
                  p.subtitle,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Xr.captionPlain,
                ),
              ),
              const SizedBox(height: 8),
              XrTag('${match.score}% match', red: true, compact: true),
              if (skills.isNotEmpty) ...[
                const SizedBox(height: 6),
                XrTags(
                  center: true,
                  children: [for (final s in skills) _SmallTag(s)],
                ),
              ],
              const Spacer(),
              if (canMessage) ...[
                const SizedBox(height: 12),
                XrPill(label: 'Message', icon: 'msg', small: true, block: true, onPressed: onMessage),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// The For You card's 9.5px skill tag (`padding:4px 8px;font-size:9.5px`).
class _SmallTag extends StatelessWidget {
  const _SmallTag(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0x0AFFFFFF),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Xr.chipBorder),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontFamily: Xr.font, fontSize: 9.5, color: Xr.strong),
      ),
    );
  }
}

/// `VIEWS.match` — "First & you", score + city tags, Overview / Overlap
/// tabs built from the real match document, Message in the dock.
class _MatchDetailPage extends StatefulWidget {
  const _MatchDetailPage({
    required this.match,
    required this.users,
    required this.canMessage,
    required this.onMessage,
  });

  final ExpansionMatch match;
  final UserProfileRepository users;
  final bool canMessage;
  final VoidCallback onMessage;

  @override
  State<_MatchDetailPage> createState() => _MatchDetailPageState();
}

class _MatchDetailPageState extends State<_MatchDetailPage> {
  int _tab = 0;
  late final Future<Map<String, dynamic>?> _them = widget.users.getUserDoc(widget.match.matchedUserId);
  late final Future<Map<String, dynamic>?> _me = () {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return uid == null ? Future<Map<String, dynamic>?>.value() : widget.users.getUserDoc(uid);
  }();

  @override
  Widget build(BuildContext context) {
    final m = widget.match;
    final myUid = FirebaseAuth.instance.currentUser?.uid;
    return XrPage(
      dock: widget.canMessage
          ? XrPill(
              label: 'Message',
              icon: 'msg',
              block: true,
              onPressed: widget.onMessage,
            )
          : null,
      child: FutureBuilder<Map<String, dynamic>?>(
        future: _them,
        builder: (context, snap) {
          final p = _MatchPerson.from(snap);
          return ListView(
            padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, widget.canMessage ? 120 : 40),
            children: [
              const XrBackBar(),
              Center(
                child: FutureBuilder<Map<String, dynamic>?>(
                  future: _me,
                  builder: (context, meSnap) {
                    final d = meSnap.data;
                    final myName = d != null ? profileDisplayName(d) : (FirebaseAuth.instance.currentUser?.displayName ?? 'You');
                    final myPhoto = d != null ? profileString(d['photo_url']) : FirebaseAuth.instance.currentUser?.photoURL;
                    return XrAvatarStack(
                      size: XrAvatarSize.lg,
                      avatars: [
                        (p.photoUrl, p.name, m.matchedUserId),
                        (myPhoto, myName, myUid),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              Text('${p.firstName} & you', textAlign: TextAlign.center, style: Xr.headline),
              const SizedBox(height: 10),
              XrTags(
                center: true,
                children: [
                  XrTag('${m.score}% match', on: true),
                  if (p.location.isNotEmpty) XrTag(p.location),
                ],
              ),
              XrTabs(labels: const ['Overview', 'Overlap'], index: _tab, onSelect: (i) => setState(() => _tab = i)),
              if (_tab == 0) ..._overview(context, p) else ..._overlap(p),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _overview(BuildContext context, _MatchPerson p) {
    final role = [p.profession, p.company].whereType<String>().join(' · ');
    final line = [
      if (role.isNotEmpty) '$role.',
      if (p.tribe != null) '${p.tribe}.',
      if (p.location.isNotEmpty) 'Based in ${p.location}.',
    ].join(' ');
    return [
      if (line.isNotEmpty) Text(line, style: Xr.bodyText),
      if (p.skills.isNotEmpty) ...[
        const XrSerifCap('Skills'),
        XrTags(children: [for (final s in p.skills) XrTag(s)]),
      ],
      if (p.wants.isNotEmpty) ...[
        const XrSerifCap('Looking for'),
        XrTags(children: [for (final s in p.wants) XrTag(s, red: true)]),
      ],
      const SizedBox(height: 22),
      Center(
        child: XrPill(
          label: 'View full profile',
          kind: XrPillKind.ghost,
          small: true,
          onPressed: () => showUserProfileModal(context, userId: widget.match.matchedUserId),
        ),
      ),
    ];
  }

  List<Widget> _overlap(_MatchPerson p) {
    final m = widget.match;
    final both = <(String, String)>[
      if (m.sameCity) ('pin', p.city != null ? 'are based in ${p.city}' : 'are based in the same city'),
      if (m.sameIndustry) ('users', p.tribe != null ? 'are in the ${p.tribe} tribe' : 'are in the same tribe'),
      for (final g in m.goalMatches.take(5)) ('trend', 'have goals that fit — $g'),
      if (m.mutualSkillBonus > 0) ('swap', 'each have skills the other is looking for'),
    ];
    final youOffer = m.bNeedsFromA.take(4).join(', ');
    final theyOffer = m.aNeedsFromB.take(4).join(', ');
    return [
      if (both.isNotEmpty) ...[
        const XrSerifCap('You both…'),
        for (final (icon, text) in both) _BothRow(icon: icon, text: text),
      ],
      if (youOffer.isNotEmpty || theyOffer.isNotEmpty) ...[
        const XrSerifCap('Skill give & get'),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: Xr.chip,
            borderRadius: BorderRadius.circular(Xr.rChip),
            border: Border.all(color: Xr.chipBorder),
          ),
          child: Row(
            children: [
              if (youOffer.isNotEmpty)
                Expanded(child: _SwapSide(caption: 'You can offer', value: youOffer)),
              if (youOffer.isNotEmpty && theyOffer.isNotEmpty) ...[
                const SizedBox(width: 14),
                const XrIcon('swap', size: 22),
                const SizedBox(width: 14),
              ],
              if (theyOffer.isNotEmpty)
                Expanded(
                  child: _SwapSide(caption: 'They can offer', value: theyOffer, end: youOffer.isNotEmpty),
                ),
            ],
          ),
        ),
      ],
      if (both.isEmpty && youOffer.isEmpty && theyOffer.isEmpty) ...[
        const SizedBox(height: 4),
        Text(m.whyLines.first, style: Xr.bodyText),
      ],
    ];
  }
}

/// `.both` — 42px red-tinted icon square + white body line.
class _BothRow extends StatelessWidget {
  const _BothRow({required this.icon, required this.text});
  final String icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0x29E41A28),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x73E41A28)),
            ),
            alignment: Alignment.center,
            child: XrIcon(icon, color: Xr.accentText),
          ),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: Xr.bodyText.copyWith(color: Colors.white))),
        ],
      ),
    );
  }
}

/// One side of the `.swaprow`.
class _SwapSide extends StatelessWidget {
  const _SwapSide({required this.caption, required this.value, this.end = false});
  final String caption;
  final String value;
  final bool end;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Text(caption, style: Xr.captionPlain),
        const SizedBox(height: 3),
        Text(
          value,
          textAlign: end ? TextAlign.right : TextAlign.left,
          style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
        ),
      ],
    );
  }
}
