import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../services/stripe_checkout_service.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';
import '../utils/event_calendar_prompt.dart';
import '../widgets/event_list_row.dart';
import '../widgets/swipe_to_pay_button.dart';

/// Events list driven by Firestore `events_mobile`.
///
/// The standalone `/events` route (pushed over the shell, e.g. from the
/// Mortarverse), so it has no tab bar or create FAB beneath it — the
/// "Host an event" action lives in the back bar. Rows are the redesign's
/// `VIEWS.events` list rows, plus the real Register / swipe-to-pay action.
class EventsScreen extends StatefulWidget {
  const EventsScreen({super.key});

  @override
  State<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends State<EventsScreen> {
  bool _eventsStreamErrorLogged = false;
  final _repo = EventsRepository();
  late final Stream<List<CommunityEvent>> _stream = _repo.watchPublishedEvents();

  Future<void> _hostEvent() async {
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'events_feed_create_blocked_suspended')) {
      return;
    }
    if (mounted) context.push('/events/create');
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return XrPage(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            sliver: SliverToBoxAdapter(
              child: XrBackBar(
                title: 'Events',
                onBack: () => context.canPop() ? context.pop() : context.go('/feed'),
                trailing: XrIconButton(icon: 'plus', tooltip: 'Host an event', onTap: _hostEvent),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 40 + bottomInset),
            sliver: StreamBuilder<List<CommunityEvent>>(
              stream: _stream,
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
                  return SliverToBoxAdapter(child: XrEmpty('Could not load events.\n${snap.error}'));
                }
                if (!snap.hasData) {
                  return const SliverToBoxAdapter(child: XrLoading());
                }
                final events = snap.data!;
                if (events.isEmpty) {
                  return const SliverToBoxAdapter(child: XrEmpty('No events found.'));
                }
                return SliverList(
                  delegate: SliverChildListDelegate(
                    eventRowsWithSections(
                      events,
                      (e, last) => EventListRow(
                        event: e,
                        uid: uid,
                        last: last,
                        onTap: () => context.push('/events/${e.id}'),
                        footer: _action(context, uid, e),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// The row's real RSVP action: View details once registered, swipe-to-pay
  /// for paid events, otherwise Register (or "Event full").
  Widget _action(BuildContext context, String? uid, CommunityEvent e) {
    final registered = uid != null && e.isRegistered(uid);
    if (registered) {
      return XrPill(
        label: 'View details',
        kind: XrPillKind.ghost,
        small: true,
        onPressed: () => context.push('/events/${e.id}'),
      );
    }
    if (!e.isFull && uid != null && e.resolvedTicketPriceCents > 0) {
      return SwipeToPayButton(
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
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: XrPill(
        label: e.isFull ? 'Event full' : 'Register',
        small: true,
        onPressed: (e.isFull || uid == null)
            ? null
            : () async {
                final currentUid = uid;
                try {
                  await _repo.register(e.id);
                  if (!context.mounted) return;
                  final fresh = await _repo.getEvent(e.id);
                  if (!context.mounted) return;
                  if (fresh != null && fresh.date != null && fresh.isRegistered(currentUid)) {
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
    );
  }
}
