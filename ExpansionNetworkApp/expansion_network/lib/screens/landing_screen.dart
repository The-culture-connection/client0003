import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../theme/expansion_board.dart';

class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key});

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen> {
  AuthController? _auth;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthController>();
    _auth!.addListener(_onAuthChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('landing_screen_started', sourceScreen: 'landing'));
      _showAccessDeniedIfNeeded();
    });
  }

  @override
  void dispose() {
    _auth?.removeListener(_onAuthChanged);
    super.dispose();
  }

  void _onAuthChanged() => _showAccessDeniedIfNeeded();

  void _showAccessDeniedIfNeeded() {
    final auth = context.read<AuthController>();
    final msg = auth.takeAccessDeniedMessage();
    if (!mounted || msg == null) return;
    final preview = msg.length > 160 ? '${msg.substring(0, 157)}…' : msg;
    unawaited(
      ExpansionAnalytics.log(
        'landing_access_denied_dialog_shown',
        sourceScreen: 'landing',
        extra: <String, Object?>{'message_preview': preview},
      ),
    );
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign-in unavailable'),
        content: Text(msg),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Same frame and parts as AppSignIn, so the landing → sign-in step
    // doesn't change look.
    return ExAuthScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('MORTARVERSE', style: Ex.wordmark),
          const SizedBox(height: 40),
          const Text('Welcome to the MORTARVERSE', style: Ex.authTitle),
          const SizedBox(height: 12),
          const Text(
            'MORTAR Alumni Network. Connect with alumni. Grow your network.',
            style: Ex.lede,
          ),
          const SizedBox(height: 40),
          ExPill(
            label: 'Sign in',
            onPressed: () {
              unawaited(
                ExpansionAnalytics.log('landing_sign_in_clicked', sourceScreen: 'landing'),
              );
              context.push('/auth/sign-in');
            },
          ),
          const SizedBox(height: 10),
          ExPill(
            label: 'Create an account',
            kind: ExPillKind.outline,
            onPressed: () {
              unawaited(
                ExpansionAnalytics.log('landing_sign_up_clicked', sourceScreen: 'landing'),
              );
              context.push('/auth/sign-up');
            },
          ),
          const SizedBox(height: 16),
          ExTextLink(
            label: 'Have an Expansion Network invite code?',
            onTap: () {
              unawaited(
                ExpansionAnalytics.log('landing_claim_invite_clicked', sourceScreen: 'landing'),
              );
              context.push('/auth/claim');
            },
          ),
        ],
      ),
    );
  }
}
