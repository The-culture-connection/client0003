import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../theme/expansion_redesign.dart';
import 'expansion_create_sheet.dart';
import 'badge_earned_session_listener.dart';
import 'expansion_tour.dart';

/// Expansion tab shell (redesign mockup `tabbar()`):
/// Home, Events, Groups, Explore, plus the create FAB.
class ExpansionShell extends StatefulWidget {
  const ExpansionShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  /// Replays the guided tour from anywhere (e.g. a "How to use the app"
  /// entry on the Profile screen).
  static void replayTour() {
    unawaited(
      ExpansionAnalytics.log('expansion_tour_replayed', sourceScreen: 'main_shell'),
    );
    _ExpansionShellState._instance?._startTour();
  }

  @override
  State<ExpansionShell> createState() => _ExpansionShellState();
}

class _ExpansionShellState extends State<ExpansionShell> {
  static _ExpansionShellState? _instance;

  // Stable keys anchored to each bottom-nav destination so the coach-mark tour
  // can spotlight them. One key per destination: unlike Material's
  // NavigationBar, which builds a separate selected and unselected icon,
  // CosmicBottomNav renders each destination as a single widget.
  final List<GlobalKey> _iconKeys = List.generate(4, (_) => GlobalKey());
  ExpansionTour? _activeTour;

  static const _destinations = [
    _NavSpec(
      label: 'Home',
      icon: 'home',
      tourTitle: 'Home',
      tourBody:
          'Your dashboard — run Smart Matching to meet members, catch up on '
          'MORTAR HQ announcements, and see recent activity from your communities.',
    ),
    _NavSpec(
      label: 'Events',
      icon: 'cal',
      tourTitle: 'Events',
      tourBody:
          'Browse and register for alumni events. Switch between All Events and '
          'the ones you\'ve already registered for.',
    ),
    _NavSpec(
      label: 'Groups',
      icon: 'users',
      tourTitle: 'Groups',
      tourBody:
          'Join communities, start discussions and meet other alumni. Tap the '
          'Create button at the top of Groups to start your own.',
    ),
    _NavSpec(
      label: 'Explore',
      icon: 'compass',
      tourTitle: 'Explore',
      tourBody:
          'Post a job, offer a skill, or search the member network — then '
          'message anyone directly from their card.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    _instance = this;
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoRunTour());
  }

  @override
  void dispose() {
    if (identical(_instance, this)) _instance = null;
    _activeTour?.finish();
    super.dispose();
  }

  Future<void> _maybeAutoRunTour() async {
    if (!mounted) return;
    if (await hasSeenExpansionTour()) return;
    // Let the first frame settle so the nav icons have a laid-out position.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    _startTour();
    await markExpansionTourSeen();
  }

  void _startTour() {
    if (!mounted) return;
    _activeTour?.finish();
    final steps = <TourStep>[
      for (var i = 0; i < _destinations.length; i++)
        TourStep(
          key: _iconKeys[i],
          title: _destinations[i].tourTitle,
          body: _destinations[i].tourBody,
        ),
    ];
    final tour = buildExpansionTour(
      steps: steps,
      onDone: () => _activeTour = null,
    );
    _activeTour = tour;
    tour.show(context: context);
  }

  @override
  Widget build(BuildContext context) {
    // Expansion redesign mockup: `.field` behind everything, the tab screens
    // scroll under a floating glass `.tabbar` (inset 14, 22 from the bottom),
    // and the `.fab` sits 14px above it on every tab. Tab screens keep
    // [Xr.tabClearance] of bottom padding so content clears both.
    final barBottom = XrTabBar.bottomInset(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const Positioned.fill(child: XrField()),
          SafeArea(
            bottom: false,
            child: BadgeEarnedSessionListener(
              child: widget.navigationShell,
            ),
          ),
          Positioned(
            right: 22,
            bottom: barBottom + 66 + 14,
            child: XrFab(onTap: () => unawaited(showExpansionCreateSheet(context))),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: barBottom,
            child: XrTabBar(
              index: widget.navigationShell.currentIndex,
              itemKeys: _iconKeys,
              items: [
                for (final d in _destinations) XrTabItem(label: d.label, icon: d.icon),
              ],
              onSelect: (i) {
                unawaited(
                  ExpansionAnalytics.log(
                    'main_tab_selected',
                    sourceScreen: 'main_shell',
                    extra: <String, Object?>{
                      'tab_index': i,
                      'tab_label': _destinations[i].label,
                    },
                  ),
                );
                widget.navigationShell.goBranch(i);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _NavSpec {
  const _NavSpec({
    required this.label,
    required this.icon,
    required this.tourTitle,
    required this.tourBody,
  });

  final String label;

  /// Mockup icon name (`tabbar()`: home, cal, users, compass).
  final String icon;
  final String tourTitle;
  final String tourBody;
}
