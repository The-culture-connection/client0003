import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';
import '../widgets/event_poster_byline.dart';
import '../widgets/event_rsvp_attendee_tile.dart';
import '../widgets/event_source_badge.dart';

/// Community feed: published [events] only (no feed posts). This is the
/// shell's Events tab, styled after Claude Design "Current app style" ›
/// AppEvents.dc.html.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

/// Section label — 11/600, .24em, uppercase, `rgba(255,255,255,.85)`.
const TextStyle _sectionLabel = TextStyle(
  fontFamily: Cosmic.fontFamily,
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 2.64,
  color: Color(0xD9FFFFFF),
);

/// Row separator — `rgba(255,255,255,.12)`.
const Color _rowRule = Color(0x1FFFFFFF);

const _weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
const _months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

class _FeedScreenState extends State<FeedScreen> {
  /// 0 = All Events, 1 = Registered Events
  int _tabIndex = 0;
  bool _eventsStreamErrorLogged = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('events_feed_tab_started', sourceScreen: 'events_feed'));
    });
  }

  List<CommunityEvent> _visibleEvents(List<CommunityEvent> all, String? uid) {
    if (_tabIndex == 0) return all;
    if (uid == null) return [];
    return all.where((e) => e.isRegistered(uid)).toList();
  }

  Future<void> _createEvent() async {
    unawaited(
      ExpansionAnalytics.log('events_feed_create_event_fab_clicked', sourceScreen: 'events_feed'),
    );
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'events_feed_create_blocked_suspended')) {
      return;
    }
    if (mounted) context.push('/events/create');
  }

  void _selectTab(int to) {
    if (to != _tabIndex) {
      unawaited(
        ExpansionAnalytics.log(
          'events_feed_subtab_changed',
          sourceScreen: 'events_feed',
          extra: <String, Object?>{'from_tab': _tabIndex, 'to_tab': to},
        ),
      );
    }
    setState(() => _tabIndex = to);
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final repo = EventsRepository();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 15, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Expanded(child: Text('Events', style: Ex.screenTitle)),
                          const SizedBox(width: 12),
                          _HeaderPill(label: 'Host an event', onTap: _createEvent),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text('Upcoming community events', style: Ex.lede),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: ExUnderlineTabs(
                  labels: const ['All Events', 'Registered Events'],
                  index: _tabIndex,
                  onSelect: _selectTab,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 18, 20, ExTabBar.clearance(context) + 20),
                sliver: StreamBuilder<List<CommunityEvent>>(
                  stream: repo.watchPublishedEvents(),
                  builder: (context, evSnap) {
                    if (evSnap.hasError) {
                      if (!_eventsStreamErrorLogged) {
                        _eventsStreamErrorLogged = true;
                        final err = evSnap.error!;
                        SchedulerBinding.instance.addPostFrameCallback((_) {
                          unawaited(
                            ExpansionAnalytics.log(
                              'events_feed_stream_error',
                              sourceScreen: 'events_feed',
                              extra: ExpansionAnalytics.errorExtras(err, code: 'watchPublishedEvents'),
                            ),
                          );
                        });
                      }
                      return SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text(
                            'Could not load events.\n${evSnap.error}',
                            style: Ex.lede,
                          ),
                        ),
                      );
                    }
                    if (!evSnap.hasData) {
                      return const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(48),
                          child: Center(child: CircularProgressIndicator(color: Ex.red)),
                        ),
                      );
                    }
                    final events = evSnap.data!;
                    if (events.isEmpty) {
                      return const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Text(
                            'No upcoming events yet.',
                            textAlign: TextAlign.center,
                            style: Ex.lede,
                          ),
                        ),
                      );
                    }
                    final visible = _visibleEvents(events, uid);
                    if (visible.isEmpty) {
                      final message = _tabIndex == 1 && uid == null
                          ? 'Sign in to see events you\'re registered for.'
                          : 'You haven\'t registered for any events yet.';
                      return SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 24, 8, 32),
                          child: Text(
                            message,
                            textAlign: TextAlign.center,
                            style: Ex.lede,
                          ),
                        ),
                      );
                    }
                    return SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final e = visible[index];
                          return _EventListTile(
                            event: e,
                            uid: uid,
                            onTap: () {
                              unawaited(
                                ExpansionAnalytics.log(
                                  'events_feed_event_tile_opened',
                                  entityId: e.id,
                                  sourceScreen: 'events_feed',
                                ),
                              );
                              context.push('/events/${e.id}');
                            },
                          );
                        },
                        childCount: visible.length,
                      ),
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

class _EventListTile extends StatelessWidget {
  const _EventListTile({required this.event, required this.uid, required this.onTap});

  final CommunityEvent event;
  final String? uid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final e = event;
    final registered = uid != null && e.isRegistered(uid!);
    final hasImage = e.imageUrl != null && e.imageUrl!.isNotEmpty;
    final meta = [
      e.time,
      e.location,
      if (!hasImage) e.eventType,
    ].where((s) => s.trim().isNotEmpty).join(' · ');

    final title = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(
            e.title,
            style: Ex.cardTitle.copyWith(fontSize: hasImage ? 16 : 14),
          ),
        ),
        if (e.isMortarHostedEvent) ...[
          const SizedBox(width: 8),
          const MortarOfficialVerifiedSeal(),
        ],
      ],
    );

    final Widget head;
    if (hasImage) {
      // "Coming up" card: 16:9 photo with the date chip, eyebrow, title, meta.
      head = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              ClipRRect(
                borderRadius: Ex.cardRadius,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: CachedNetworkImage(
                    imageUrl: e.imageUrl!,
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(color: Ex.slot),
                    errorWidget: (_, __, ___) => Container(color: Ex.slot),
                  ),
                ),
              ),
              Positioned(top: 10, left: 10, child: _DateChip(date: e.date, small: true)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: ExEyebrow(e.eventType)),
              if (registered) const _RegisteredTag(),
            ],
          ),
          const SizedBox(height: 3),
          title,
          if (meta.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(meta, style: Ex.meta),
          ],
        ],
      );
    } else {
      // "This week" row: red date block + title + meta.
      head = Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _DateChip(date: e.date),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(meta, style: Ex.meta),
                ],
              ],
            ),
          ),
          if (registered) ...[
            const SizedBox(width: 10),
            const _RegisteredTag(),
          ],
        ],
      );
    }

    return InkWell(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.only(top: hasImage ? 12 : 14, bottom: 14),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _rowRule)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head,
            if (e.isMortarHostedEvent) ...[
              const SizedBox(height: 10),
              EventSourceBadges(event: e, dense: true),
            ],
            if (e.showsMemberPoster) ...[
              const SizedBox(height: 10),
              EventPosterByline(userId: e.createdBy!, dense: true),
            ],
            const SizedBox(height: 8),
            Text('${e.registeredCount} registered', style: Ex.meta),
            if (e.registeredCount > 0) ...[
              const SizedBox(height: 14),
              const Text('RSVPS', style: _sectionLabel),
              const SizedBox(height: 8),
              ...e.registeredUsers
                  .take(5)
                  .map((id) => EventRsvpAttendeeTile(userId: id, dense: true)),
              if (e.registeredCount > 5)
                ExTextLink(
                  label: 'View all ${e.registeredCount} RSVPs',
                  center: false,
                  onTap: () => context.push('/events/${e.id}'),
                ),
            ],
            const SizedBox(height: 12),
            ExPill(
              label: 'View details',
              kind: ExPillKind.outline,
              height: 40,
              onPressed: onTap,
            ),
          ],
        ),
      ),
    );
  }
}

/// 36px outline pill in the header ("Host an event").
class _HeaderPill extends StatelessWidget {
  const _HeaderPill({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const StadiumBorder(side: BorderSide(color: Colors.white)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          child: Text(
            label.toUpperCase(),
            style: Ex.pill.copyWith(color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// Red date block: weekday over day (list rows, 52px wide) or month over day
/// (the small chip on a photo card).
class _DateChip extends StatelessWidget {
  const _DateChip({required this.date, this.small = false});

  final DateTime? date;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final d = date;
    final top = d == null ? '' : (small ? _months[d.month - 1] : _weekdays[d.weekday - 1]);
    final day = d == null ? 'TBD' : '${d.day}';
    return Container(
      width: small ? null : 52,
      padding: small
          ? const EdgeInsets.symmetric(horizontal: 9, vertical: 5)
          : const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        color: Ex.red,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (top.isNotEmpty)
            Text(
              top,
              style: TextStyle(
                fontFamily: Cosmic.fontFamily,
                fontSize: small ? 9 : 10,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          Text(
            day,
            style: TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: d == null ? 13 : (small ? 14 : 17),
              height: 1,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

/// The "Registered" marker, in the design's gold "You're going" treatment.
class _RegisteredTag extends StatelessWidget {
  const _RegisteredTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      alignment: Alignment.center,
      decoration: const ShapeDecoration(
        shape: StadiumBorder(side: BorderSide(color: Ex.gold)),
      ),
      child: Text(
        'REGISTERED',
        style: Ex.pill.copyWith(fontSize: 10, letterSpacing: 0.8, color: Ex.gold),
      ),
    );
  }
}
