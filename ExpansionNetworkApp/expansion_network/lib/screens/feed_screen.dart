import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import '../widgets/event_list_row.dart';

/// Community feed: published [events] only (no feed posts). This is the
/// shell's Events tab — the redesign's `VIEWS.events`. The mockup's
/// headline toggle is the app's real two lists (All events / Registered).
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  /// 0 = All Events, 1 = Registered Events
  int _tabIndex = 0;
  bool _eventsStreamErrorLogged = false;
  final _repo = EventsRepository();
  late final Stream<List<CommunityEvent>> _stream = _repo.watchPublishedEvents();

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

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            sliver: SliverToBoxAdapter(child: _header()),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, Xr.tabClearance),
            sliver: StreamBuilder<List<CommunityEvent>>(
              stream: _stream,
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
                  return SliverToBoxAdapter(child: XrEmpty('Could not load events.\n${evSnap.error}'));
                }
                if (!evSnap.hasData) {
                  return const SliverToBoxAdapter(child: XrLoading());
                }
                final events = evSnap.data!;
                if (events.isEmpty) {
                  return const SliverToBoxAdapter(child: XrEmpty('No upcoming events yet.'));
                }
                final visible = _visibleEvents(events, uid);
                if (visible.isEmpty) {
                  final message = _tabIndex == 1 && uid == null
                      ? 'Sign in to see events you\'re registered for.'
                      : 'You haven\'t registered for any events yet.';
                  return SliverToBoxAdapter(child: XrEmpty(message));
                }
                return SliverList(
                  delegate: SliverChildListDelegate(
                    eventRowsWithSections(
                      visible,
                      (e, last) => EventListRow(
                        event: e,
                        uid: uid,
                        last: last,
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

  /// `VIEWS.events` header: the big headline toggle and today's date.
  Widget _header() {
    Widget toggle(String label, int i) => Semantics(
          button: true,
          selected: _tabIndex == i,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectTab(i),
            child: Opacity(opacity: _tabIndex == i ? 1 : .35, child: Text(label, style: Xr.headline)),
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 16),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                toggle('All events', 0),
                const SizedBox(width: 16),
                toggle('Registered', 1),
              ],
            ),
          ),
        ),
        Transform.translate(
          offset: const Offset(0, -8),
          child: Text(formatEventDate(DateTime.now()), style: Xr.captionPlain),
        ),
      ],
    );
  }
}
