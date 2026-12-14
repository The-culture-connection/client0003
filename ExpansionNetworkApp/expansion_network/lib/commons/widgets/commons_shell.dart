import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/expansion_redesign.dart';

/// Bottom-nav shell for "The Commons" — the shared/universal features
/// (profile editing, direct messages, badges/certificates) that live outside
/// both the Expansion and Conference "shops", reached from its own tile on
/// the Mortarverse chooser rather than being duplicated inside each app.
///
/// Chrome matches the Expansion redesign shell: `.field` behind the branches
/// and the floating glass `.tabbar` (inset 14, 22 from the bottom). No FAB.
/// Branch screens keep [Xr.tabClearance] of bottom padding to clear the bar.
class CommonsShell extends StatefulWidget {
  const CommonsShell({required this.navigationShell, super.key});

  final StatefulNavigationShell navigationShell;

  @override
  State<CommonsShell> createState() => _CommonsShellState();
}

class _CommonsShellState extends State<CommonsShell> {
  /// Mockup icon names from `expansion_redesign_icons.dart`.
  static const _destinations = [
    XrTabItem(label: 'Profile', icon: 'users'),
    XrTabItem(label: 'Messages', icon: 'msg'),
    XrTabItem(label: 'Badges', icon: 'star'),
  ];

  /// One-time "what is The Commons" explainer (beta feedback: "needs to be
  /// instructions on what 'the commons' is"). Hidden once dismissed.
  static const String _introSeenPrefsKey = 'commons_intro_seen_v1';

  bool _showIntro = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadIntroSeen());
  }

  Future<void> _loadIntroSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      if (prefs.getBool(_introSeenPrefsKey) != true) {
        setState(() => _showIntro = true);
      }
    } catch (_) {
      // Prefs unavailable — skip the banner rather than nag on every visit.
    }
  }

  Future<void> _dismissIntro() async {
    setState(() => _showIntro = false);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_introSeenPrefsKey, true);
    } catch (_) {
      // Best-effort persistence only.
    }
  }

  Widget _introBanner(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
      child: XrChip(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            const Expanded(
              child: Text(
                'Welcome to The Commons — your community space. Your profile, '
                'direct messages, and badges all live here.',
                style: TextStyle(fontFamily: Xr.font, fontSize: 11.5, height: 1.4, fontWeight: FontWeight.w300, color: Xr.body),
              ),
            ),
            const SizedBox(width: 8),
            XrIconButton(
              icon: 'x',
              size: 32,
              round: true,
              tooltip: 'Dismiss',
              onTap: () => unawaited(_dismissIntro()),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final barBottom = XrTabBar.bottomInset(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const Positioned.fill(child: XrField()),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                if (_showIntro) _introBanner(context),
                Expanded(child: widget.navigationShell),
              ],
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: barBottom,
            child: XrTabBar(
              index: widget.navigationShell.currentIndex,
              items: _destinations,
              onSelect: widget.navigationShell.goBranch,
            ),
          ),
        ],
      ),
    );
  }
}
