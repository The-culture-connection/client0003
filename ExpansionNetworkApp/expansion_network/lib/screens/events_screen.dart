import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../services/stripe_checkout_service.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/content_action_guard.dart';
import '../utils/event_calendar_prompt.dart';
import '../widgets/event_poster_byline.dart';
import '../widgets/event_rsvp_attendee_tile.dart';
import '../widgets/event_source_badge.dart';
import '../widgets/swipe_to_pay_button.dart';

/// Events list driven by Firestore `events_mobile`.
///
/// Styled after Claude Design "Current app style" › AppEvents.dc.html. This
/// screen is the standalone `/events` route (pushed over the shell from the
/// Mortarverse), so it has no tab bar beneath it.
class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key});

  @override
  State<EventsScreen> createState() => _EventsScreenState();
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

class _EventsScreenState extends State<EventsScreen> {
  bool _eventsStreamErrorLogged = false;

  Future<void> _hostEvent() async {
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'events_feed_create_blocked_suspended')) {
      return;
    }
    if (mounted) context.push('/events/create');
  }

  @override
  Widget build(BuildContext context) {
    final repo = EventsRepository();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: _header(context)),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(20, 18, 20, 40 + bottomInset),
                  sliver: StreamBuilder<List<CommunityEvent>>(
                    stream: repo.watchPublishedEvents(),
                    builder: (context, snap) {
                      if (snap.hasError) {
                        if (!_eventsStreamErrorLogged) {
                          _eventsStreamErrorLogged = true;
                          final err = snap.error!;
                          SchedulerBinding.instance.addPostFrameCallback((_) {
                            unawaited(
                              ExpansionAnalytics.log(
                                'events_feed_stream_error',
                                sourceScreen: 'events_list',
                                extra: ExpansionAnalytics.errorExtras(err, code: 'watchPublishedEvents'),
                              ),
                            );
                          });
                        }
                        return SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 24),
                            child: Text(
                              'Could not load events.\n${snap.error}',
                              style: Ex.lede,
                            ),
                          ),
                        );
                      }
                      if (!snap.hasData) {
                        return const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.all(48),
                            child: Center(child: CircularProgressIndicator(color: Ex.red)),
                          ),
                        );
                      }
                      final events = snap.data!;
                      if (events.isEmpty) {
                        return const SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.symmetric(vertical: 32),
                            child: Text(
                              'No events found.',
                              textAlign: TextAlign.center,
                              style: Ex.lede,
                            ),
                          ),
                        );
                      }

                      return SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) => _eventItem(context, repo, uid, events[index]),
                          childCount: events.length,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// "Events" h1 with the outline "Host an event" pill (AppEvents header).
  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 15, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Shown when this screen was pushed (e.g. from the Mortarverse);
          // the events list previously had no way back.
          if (context.canPop())
            Align(
              alignment: Alignment.centerLeft,
              child: Transform.translate(
                offset: const Offset(-10, 0),
                child: ExBackButton(onTap: () => context.pop()),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const Expanded(child: Text('Events', style: Ex.screenTitle)),
              const SizedBox(width: 12),
              _HeaderPill(label: 'Host an event', onTap: _hostEvent),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Discover upcoming opportunities', style: Ex.lede),
        ],
      ),
    );
  }

  Widget _eventItem(
    BuildContext context,
    EventsRepository repo,
    String? uid,
    CommunityEvent e,
  ) {
    final registered = uid != null && e.isRegistered(uid);
    final hasImage = e.imageUrl != null && e.imageUrl!.isNotEmpty;
    final meta = [
      e.time,
      e.location,
      if (!hasImage) e.eventType,
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    final extraMeta = [
      if (e.resolvedTicketPriceCents > 0)
        '\$${(e.resolvedTicketPriceCents / 100).toStringAsFixed(2)} to register',
      '${e.registeredCount} attending',
    ].join(' · ');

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

    return Container(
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
          Text(extraMeta, style: Ex.meta),
          if (e.registeredCount > 0) ...[
            const SizedBox(height: 14),
            Text('RSVPS', style: _sectionLabel),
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
          if (registered)
            ExPill(
              label: 'View details',
              kind: ExPillKind.outline,
              height: 40,
              onPressed: () => context.push('/events/${e.id}'),
            )
          else if (!e.isFull && uid != null && e.resolvedTicketPriceCents > 0)
            SwipeToPayButton(
              priceCents: e.resolvedTicketPriceCents,
              onConfirmed: () async {
                try {
                  await StripeCheckoutService().checkoutEventTicket(
                    context: context,
                    eventId: e.id,
                  );
                } catch (err) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('$err')),
                  );
                }
              },
            )
          else
            ExPill(
              label: e.isFull ? 'Event full' : 'Register',
              height: 40,
              onPressed: (e.isFull || uid == null)
                  ? null
                  : () async {
                      final currentUid = uid;
                      try {
                        await repo.register(e.id);
                        if (!context.mounted) return;
                        final fresh = await repo.getEvent(e.id);
                        if (!context.mounted) return;
                        if (fresh != null &&
                            fresh.date != null &&
                            fresh.isRegistered(currentUid)) {
                          await showPostRegisterCalendarSheet(context, fresh);
                        }
                      } catch (err) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('$err')),
                        );
                      }
                    },
            ),
        ],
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
    final label = Column(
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
    );
    return Container(
      width: small ? null : 52,
      padding: small
          ? const EdgeInsets.symmetric(horizontal: 9, vertical: 5)
          : const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        color: Ex.red,
        borderRadius: BorderRadius.circular(14),
      ),
      child: label,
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
