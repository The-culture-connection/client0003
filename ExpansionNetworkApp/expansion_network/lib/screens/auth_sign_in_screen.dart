import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../theme/expansion_board.dart';

class AuthSignInScreen extends StatefulWidget {
  const AuthSignInScreen({super.key});

  @override
  State<AuthSignInScreen> createState() => _AuthSignInScreenState();
}

class _AuthSignInScreenState extends State<AuthSignInScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log('auth_sign_in_screen_started', sourceScreen: 'auth_sign_in'),
      );
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    // Held across the awaits below: signing in makes the router redirect off
    // `/auth/*`, which unmounts this screen — reading it from `context`
    // afterwards would be too late to flag the welcome intro.
    final auth = context.read<AuthController>();
    await ExpansionAnalytics.log('auth_sign_in_submitted', sourceScreen: 'auth_sign_in');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
      auth.markWelcomeIntroPending();
      if (mounted) {
        await ExpansionAnalytics.log('auth_sign_in_succeeded', sourceScreen: 'auth_sign_in');
        if (!mounted) return;
        context.go('/session');
      }
    } on FirebaseAuthException catch (e) {
      await ExpansionAnalytics.log(
        'auth_sign_in_failed',
        sourceScreen: 'auth_sign_in',
        extra: <String, Object?>{'code': e.code},
      );
      setState(() => _error = e.message ?? e.code);
    } catch (e) {
      await ExpansionAnalytics.log(
        'auth_sign_in_failed',
        sourceScreen: 'auth_sign_in',
        extra: <String, Object?>{'code': 'unknown'},
      );
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Claude Design "Current app style" › AppSignIn.dc.html.
    return ExAuthScaffold(
      onBack: () {
        unawaited(
          ExpansionAnalytics.log('auth_sign_in_back_to_landing', sourceScreen: 'auth_sign_in'),
        );
        context.go('/');
      },
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('MORTARVERSE', style: Ex.wordmark),
            const SizedBox(height: 40),
            const Text('Sign in to Expansion', style: Ex.authTitle),
            const SizedBox(height: 12),
            const Text(
              'The invite-only network for MORTAR alumni and partners.',
              style: Ex.lede,
            ),
            const SizedBox(height: 34),
            ExUnderlineField(
              label: 'Email',
              hint: 'you@business.com',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter your email' : null,
            ),
            const SizedBox(height: 18),
            ExUnderlineField(
              label: 'Password',
              hint: '••••••••',
              controller: _password,
              obscure: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: Ex.meta.copyWith(color: Ex.live)),
            ],
            const SizedBox(height: 30),
            ExPill(label: 'Sign in', busy: _busy, onPressed: _submit),
            const SizedBox(height: 10),
            ExPill(
              label: 'I have an invite code',
              kind: ExPillKind.outline,
              onPressed: () {
                unawaited(
                  ExpansionAnalytics.log('auth_sign_in_navigate_to_claim', sourceScreen: 'auth_sign_in'),
                );
                context.push('/auth/claim');
              },
            ),
            const SizedBox(height: 16),
            ExTextLink(
              label: 'New here? Create an account',
              onTap: () => context.push('/auth/sign-up'),
            ),
          ],
        ),
      ),
    );
  }
}
