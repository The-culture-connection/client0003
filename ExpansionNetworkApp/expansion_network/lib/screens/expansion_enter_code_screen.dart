import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../services/expansion_session_service.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';

/// For an **already signed-in** account (open sign-up, or Conference-only)
/// that wants to unlock the Expansion Network. Unlike [AuthClaimScreen] (which
/// creates a brand-new Auth account from a code), this just links an invite
/// code to the current account via the authenticated `finalizeInviteClaim`
/// callable, then reloads the session gate.
class ExpansionEnterCodeScreen extends StatefulWidget {
  const ExpansionEnterCodeScreen({super.key});

  @override
  State<ExpansionEnterCodeScreen> createState() => _ExpansionEnterCodeScreenState();
}

class _ExpansionEnterCodeScreenState extends State<ExpansionEnterCodeScreen> {
  final _code = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _session = ExpansionSessionService();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log('expansion_enter_code_screen_started', sourceScreen: 'expansion_enter_code'),
      );
    });
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String _mapError(String? code) {
    switch (code) {
      case 'NOT_ELIGIBLE':
        return 'This email is not on the Expansion Network invite list.';
      case 'USED':
        return 'This invite code has already been used.';
      case 'EXPIRED':
        return 'This invite code has expired. Please contact an administrator for a new one.';
      case 'NO_INVITE':
      case 'INVALID':
      case 'REVOKED':
      default:
        return 'This invite code is invalid.';
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    await ExpansionAnalytics.log('expansion_enter_code_submitted', sourceScreen: 'expansion_enter_code');
    try {
      final data = await _session.finalizeInviteClaim(inviteCode: _code.text);
      if (data['ok'] != true) {
        final code = data['code'] as String?;
        final msg = data['message'] as String?;
        await ExpansionAnalytics.log(
          'expansion_enter_code_failed',
          sourceScreen: 'expansion_enter_code',
          extra: <String, Object?>{'error_code': code ?? 'unknown'},
        );
        setState(() => _error = msg ?? _mapError(code));
        return;
      }
      await ExpansionAnalytics.log('expansion_enter_code_succeeded', sourceScreen: 'expansion_enter_code');
      if (!mounted) return;
      await context.read<AuthController>().reloadProfileGate();
      if (!mounted) return;
      // Straight into the Networking Hall rather than back to the Mortarverse
      // chooser — the router's redirect guard still forces `/onboarding` first
      // if that's somehow still needed, so this is safe even in that edge case.
      context.go('/home');
    } catch (e) {
      await ExpansionAnalytics.log(
        'expansion_enter_code_failed',
        sourceScreen: 'expansion_enter_code',
        extra: ExpansionAnalytics.errorExtras(e, code: 'finalize_invite'),
      );
      setState(() => _error = userMessageForFirebaseCallableError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _back() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/mortarverse');
    }
  }

  /// New accounts continue to onboarding (the router then ends it in the
  /// Mortarverse); onboarded accounts go straight to the Mortarverse.
  Future<void> _noCode() async {
    final auth = context.read<AuthController>();
    await ExpansionAnalytics.log('expansion_enter_code_skipped', sourceScreen: 'expansion_enter_code');
    if (!mounted) return;
    if (auth.needsExpansionOnboarding == true) {
      auth.skipInviteCode();
      context.go('/onboarding');
    } else {
      context.go('/mortarverse');
    }
  }

  /// For a new account made with the wrong email: codes are tied to the email
  /// they were sent to, so the fix is a different account.
  Future<void> _signOut() async {
    await FirebaseAuth.instance.signOut();
    if (mounted) context.go('/');
  }

  @override
  Widget build(BuildContext context) {
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    // Part of sign-up (account → code → onboarding): there is nothing to go
    // back to, so the exits are "I don't have a code" and signing out.
    final signingUp = context.watch<AuthController>().needsExpansionOnboarding == true;
    // Claude Design "Current app style" › AppEnterCode.dc.html: black frame,
    // red planet top-right, 20px gutters, 44px back chevron, no texture strip.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (signingUp)
                      const SizedBox(height: 44)
                    else
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Transform.translate(
                          offset: const Offset(-10, 0),
                          child: ExBackButton(tooltip: 'Back to the MORTARVERSE', onTap: _back),
                        ),
                      ),
                    const SizedBox(height: 24),
                    const Text('Enter your invite code', style: _title),
                    const SizedBox(height: 12),
                    const Text(
                      'Your code came from MORTAR when you finished a program or joined as a partner.',
                      style: Ex.lede,
                    ),
                    const SizedBox(height: 34),
                    _CodeField(controller: _code),
                    const SizedBox(height: 30),
                    _ReadOnlyUnderline(label: 'Email', value: email.isEmpty ? '--' : email),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!, style: Ex.meta.copyWith(color: Ex.live)),
                    ],
                    const SizedBox(height: 30),
                    ExPill(label: 'Unlock Expansion Network', busy: _busy, onPressed: _busy ? null : _submit),
                    const SizedBox(height: 10),
                    ExPill(
                      label: 'I don’t have a code',
                      kind: ExPillKind.outline,
                      onPressed: _busy ? null : _noCode,
                    ),
                    if (signingUp) ...[
                      const SizedBox(height: 14),
                      Center(
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: Ex.muted,
                            minimumSize: const Size(44, 44),
                          ),
                          onPressed: _busy ? null : _signOut,
                          child: const Text(
                            'Wrong email? Sign out',
                            style: TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// AppEnterCode h1 — 31/600, 1.15, .01em.
  static const TextStyle _title = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 31,
    height: 1.15,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.31,
    color: Colors.white,
  );
}

/// The invite-code entry, drawn like the design's code row: 60px tall,
/// 20/600 characters, a 2px white underline that turns gold while typing.
/// Invite codes are 10 characters, so one field stands in for the mockup's
/// six boxes.
class _CodeField extends StatelessWidget {
  const _CodeField({required this.controller});

  final TextEditingController controller;

  static UnderlineInputBorder _line(Color c) => UnderlineInputBorder(borderSide: BorderSide(color: c, width: 2));

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Invite code',
      textField: true,
      child: TextFormField(
        controller: controller,
        autocorrect: false,
        textAlign: TextAlign.center,
        cursorColor: Ex.gold,
        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter your code' : null,
        style: const TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: 4,
          color: Colors.white,
        ),
        decoration: InputDecoration(
          hintText: 'Invite code',
          hintStyle: const TextStyle(
            fontFamily: Cosmic.fontFamily,
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: Ex.hairline,
          ),
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 17),
          border: _line(Colors.white),
          enabledBorder: _line(Colors.white),
          focusedBorder: _line(Ex.gold),
          errorBorder: _line(Ex.live),
          focusedErrorBorder: _line(Ex.live),
        ),
      ),
    );
  }
}

/// The signed-in email in the design's underline-field shape. Read-only: the
/// code is linked to the current account.
class _ReadOnlyUnderline extends StatelessWidget {
  const _ReadOnlyUnderline({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label.toUpperCase(), style: Ex.eyebrow.copyWith(color: Ex.muted)),
        const SizedBox(height: 6),
        Container(
          height: 44,
          alignment: Alignment.centerLeft,
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Ex.hairline, width: 1.5)),
          ),
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}
