import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_board.dart';

/// Open account creation: name, email and password only. Anyone can create a
/// Mortarverse account this way. Afterwards the router sends accounts without
/// Expansion access to [ExpansionEnterCodeScreen] before onboarding. Mirrors
/// [AuthSignInScreen]'s structure and look.
class AuthSignUpScreen extends StatefulWidget {
  const AuthSignUpScreen({super.key});

  @override
  State<AuthSignUpScreen> createState() => _AuthSignUpScreenState();
}

class _AuthSignUpScreenState extends State<AuthSignUpScreen> {
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log('auth_sign_up_screen_started', sourceScreen: 'auth_sign_up'),
      );
    });
  }

  @override
  void dispose() {
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    // Held across the awaits below — see AuthSignInScreen._submit for why.
    final auth = context.read<AuthController>();
    await ExpansionAnalytics.log('auth_sign_up_submitted', sourceScreen: 'auth_sign_up');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _email.text.trim(),
        password: _password.text,
      );
      // The name is the only profile data collected here; onboarding picks it
      // up from the user doc instead of asking again. Best effort: the account
      // already exists, so a failed write must not strand the user on this
      // screen — onboarding asks for any name it cannot find.
      if (cred.user != null) {
        try {
          await UserProfileRepository().saveSignUpName(
            firstName: _firstName.text.trim(),
            lastName: _lastName.text.trim(),
          );
        } catch (e) {
          await ExpansionAnalytics.log(
            'auth_sign_up_name_save_failed',
            sourceScreen: 'auth_sign_up',
            extra: ExpansionAnalytics.errorExtras(e, code: 'save_sign_up_name'),
          );
        }
      }
      auth.markWelcomeIntroPending();
      if (mounted) {
        await ExpansionAnalytics.log('auth_sign_up_succeeded', sourceScreen: 'auth_sign_up');
        if (!mounted) return;
        context.go('/session');
      }
    } on FirebaseAuthException catch (e) {
      await ExpansionAnalytics.log(
        'auth_sign_up_failed',
        sourceScreen: 'auth_sign_up',
        extra: <String, Object?>{'code': e.code},
      );
      setState(() {
        _error = e.code == 'email-already-in-use'
            ? 'An account already exists for this email. Try signing in instead.'
            : e.message ?? e.code;
      });
    } catch (e) {
      await ExpansionAnalytics.log(
        'auth_sign_up_failed',
        sourceScreen: 'auth_sign_up',
        extra: <String, Object?>{'code': 'unknown'},
      );
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // No artboard of its own: built from AppSignIn's parts so the two read as
    // one flow.
    return ExAuthScaffold(
      onBack: () => context.go('/'),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('MORTARVERSE', style: Ex.wordmark),
            const SizedBox(height: 40),
            const Text('Create your account', style: Ex.authTitle),
            const SizedBox(height: 12),
            const Text(
              'Got an Expansion Network invite? Sign up with the email it was '
              'sent to — you’ll enter your code next.',
              style: Ex.lede,
            ),
            const SizedBox(height: 34),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ExUnderlineField(
                    label: 'First name',
                    hint: 'Jasmine',
                    controller: _firstName,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    validator: (v) => (v?.trim() ?? '').isEmpty ? 'Enter your first name' : null,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ExUnderlineField(
                    label: 'Last name',
                    hint: 'Carter',
                    controller: _lastName,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    validator: (v) => (v?.trim() ?? '').isEmpty ? 'Enter your last name' : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ExUnderlineField(
              label: 'Email',
              hint: 'you@business.com',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              validator: (v) {
                final t = v?.trim() ?? '';
                if (t.isEmpty) return 'Enter your email';
                if (!t.contains('@')) return 'Enter a valid email';
                return null;
              },
            ),
            const SizedBox(height: 18),
            ExUnderlineField(
              label: 'Password · min 6 characters',
              hint: '••••••••',
              controller: _password,
              obscure: !_showPassword,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              validator: (v) => (v == null || v.length < 6) ? 'At least 6 characters' : null,
              suffix: IconButton(
                tooltip: _showPassword ? 'Hide password' : 'Show password',
                icon: Icon(
                  _showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                  color: Ex.muted,
                  size: 20,
                ),
                onPressed: () => setState(() => _showPassword = !_showPassword),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: Ex.meta.copyWith(color: Ex.live)),
            ],
            const SizedBox(height: 30),
            ExPill(label: 'Create account', busy: _busy, onPressed: _submit),
            const SizedBox(height: 10),
            ExPill(
              label: 'I already have an account',
              kind: ExPillKind.outline,
              onPressed: () => context.push('/auth/sign-in'),
            ),
          ],
        ),
      ),
    );
  }
}
