import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../conference/current_conference_holder.dart';
import '../services/conference_matches_repository.dart';
import '../services/dm_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../widgets/user_profile_modal.dart';

/// The people you've matched with in conference networking.
///
/// Two live sections — "Haven't talked yet" (mutual matches whose DM never got
/// past the auto-seeded icebreaker) and "Your matches" (everyone) — plus a
/// teaser note standing in for "who liked you": likes are stored owner-read
/// only with no queryable target field (the mutual-match secret), so pending
/// admirers can't be listed or even counted client-side, by design.
class MatchesScreen extends StatefulWidget {
  const MatchesScreen({super.key});

  @override
  State<MatchesScreen> createState() => _MatchesScreenState();
}

class _MatchesScreenState extends State<MatchesScreen> {
  final _matchesRepo = ConferenceMatchesRepository();
  final _dm = DmRepository();

  bool _loading = true;
  String? _error;
  List<MutualMatch> _matches = const [];

  /// Thread ids where a real conversation happened (more than the seeded
  /// icebreaker): the thread doc's `updated_at` has moved past `created_at`.
  Set<String> _talkedThreadIds = const {};
  StreamSubscription<List<DocumentSnapshot<Map<String, dynamic>>>>? _threadsSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('matches_screen_started', sourceScreen: 'matches'));
    });
    _threadsSub = _dm.watchMyThreadDocs().listen((docs) {
      if (!mounted) return;
      final talked = <String>{};
      for (final d in docs) {
        final data = d.data();
        final created = data?['created_at'];
        final updated = data?['updated_at'];
        // The networking flow seeds the thread + icebreaker in one server
        // transaction, so both timestamps are identical until someone actually
        // replies. Missing timestamps (pending server write) count as talked —
        // the user just sent something themselves.
        final onlySeed = created is Timestamp && updated is Timestamp && created == updated;
        if (!onlySeed) talked.add(d.id);
      }
      setState(() => _talkedThreadIds = talked);
    }, onError: (_) {});
    _load();
  }

  @override
  void dispose() {
    _threadsSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final matches = await _matchesRepo.loadMyMatches();
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Couldn\'t load your matches. Pull to retry.';
      });
      unawaited(
        ExpansionAnalytics.log(
          'matches_screen_load_failed',
          sourceScreen: 'matches',
          extra: ExpansionAnalytics.errorExtras(e, code: 'load_matches'),
        ),
      );
    }
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/commons/messages');
    }
  }

  void _openChat(MutualMatch m, {required String source}) {
    unawaited(
      ExpansionAnalytics.log(
        'matches_say_hello_tapped',
        entityId: m.partnerUid,
        sourceScreen: 'matches',
        extra: <String, Object?>{'source': source},
      ),
    );
    // Same handoff the networking match overlay uses: the chat screen +
    // DmRepository open (or create on first send) the deterministic 1:1 thread.
    context.push('/messages/direct/${m.partnerUid}');
  }

  bool _hasTalked(MutualMatch m) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    if (me == null) return false;
    return _talkedThreadIds.contains(dmThreadIdForUsers(me, m.partnerUid));
  }

  @override
  Widget build(BuildContext context) {
    final notTalked = _matches.where((m) => !_hasTalked(m)).toList();
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    // Claude Design "Current app style" › AppMatches.dc.html vocabulary.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: ExBackButton(onTap: _back),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 6, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Matches', style: Ex.screenTitle),
                      SizedBox(height: 8),
                      Text(
                        'People you\'ve connected with in the Networking Zone.',
                        style: Ex.meta,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    color: Ex.red,
                    onRefresh: _load,
                    child: _loading
                        ? const Center(child: CircularProgressIndicator(color: Ex.red))
                        : ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(20, 18, 20, 30 + bottomInset),
                            children: [
                              if (_error != null) _errorBanner(_error!),
                              _likedYouTeaser(),
                              const SizedBox(height: 28),
                              if (_matches.isEmpty && _error == null)
                                _emptyState()
                              else ...[
                                if (notTalked.isNotEmpty) ...[
                                  _sectionHeader('Haven\'t talked yet',
                                      'Say hello before the moment passes.'),
                                  for (final m in notTalked) _matchRow(m, talked: false),
                                  const SizedBox(height: 28),
                                ],
                                _sectionHeader('Your matches',
                                    'Everyone you\'ve mutually connected with.'),
                                for (final m in _matches) _matchRow(m, talked: _hasTalked(m)),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// AppExplore section label: 11/600, .24em, uppercase, white .85.
  static const _sectionLabel = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 2.64,
    color: Color(0xD9FFFFFF),
  );

  Widget _sectionHeader(String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title.toUpperCase(), style: _sectionLabel),
          const SizedBox(height: 6),
          Text(subtitle, style: Ex.meta),
        ],
      ),
    );
  }

  /// AppMatches list row: 56px photo, 14/700 name, 12px muted line, 1px rule.
  Widget _matchRow(MutualMatch m, {required bool talked}) {
    final preview = [
      if (m.profession.isNotEmpty) m.profession,
      if (m.reason != null) m.reason!,
    ].join(' · ');
    final name = m.displayName.trim();
    final hasPhoto = m.photoUrl.isNotEmpty;
    return InkWell(
      onTap: () => _openChat(m, source: talked ? 'match_row' : 'not_talked_row'),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Ex.rule)),
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: () => showUserProfileModal(context, userId: m.partnerUid),
              child: CircleAvatar(
                radius: 28,
                backgroundColor: Ex.slot,
                backgroundImage: hasPhoto ? NetworkImage(m.photoUrl) : null,
                onBackgroundImageError: hasPhoto ? (_, __) {} : null,
                child: hasPhoto
                    ? null
                    : Text(
                        name.isEmpty ? '?' : name[0].toUpperCase(),
                        style: const TextStyle(
                          fontFamily: Cosmic.fontFamily,
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    m.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: Cosmic.fontFamily,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    preview.isEmpty ? 'Matched at ${m.conferenceName}' : preview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Ex.meta,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (talked)
              const Icon(Icons.chevron_right_rounded, color: Ex.muted)
            else
              ExPill(
                label: 'Say hello',
                height: 40,
                expand: false,
                onPressed: () => _openChat(m, source: 'say_hello_button'),
              ),
          ],
        ),
      ),
    );
  }

  /// "Matched you" stand-in. Incoming likes are server-side secrets (owner-read
  /// only, no queryable target field), so neither a list nor a count is
  /// possible client-side — and surfacing them would spoil the reveal the
  /// swipe flow is built around. This explains that instead.
  Widget _likedYouTeaser() {
    final canSwipe = CurrentConferenceHolder.instance.isOpenForEntry;
    return ExGlassCard(
      child: Row(
        children: [
          const Icon(Icons.lock_outline_rounded, size: 20, color: Ex.muted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              canSwipe
                  ? 'Who liked you stays secret until it\'s mutual — keep swiping in the Networking Zone to reveal your next match.'
                  : 'Who liked you stays secret until it\'s mutual. New matches appear here as soon as you both connect.',
              style: Ex.meta,
            ),
          ),
          if (canSwipe) ...[
            const SizedBox(width: 10),
            ExPill(
              label: 'Swipe',
              kind: ExPillKind.outline,
              height: 40,
              expand: false,
              onPressed: () => context.push('/conference/network'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _emptyState() {
    final canSwipe = CurrentConferenceHolder.instance.isOpenForEntry;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Column(
        children: [
          const Icon(Icons.favorite_outline_rounded, size: 44, color: Ex.muted),
          const SizedBox(height: 14),
          Text('No matches yet', style: Ex.cardTitle.copyWith(fontSize: 16)),
          const SizedBox(height: 6),
          const Text(
            'When you and another attendee both swipe right in the Networking Zone, they\'ll show up here.',
            textAlign: TextAlign.center,
            style: Ex.lede,
          ),
          if (canSwipe) ...[
            const SizedBox(height: 18),
            ExPill(
              label: 'Start swiping',
              onPressed: () => context.push('/conference/network'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _errorBanner(String message) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: ExGlassCard(
        padding: const EdgeInsets.all(12),
        child: Text(message, style: Ex.meta),
      ),
    );
  }
}
