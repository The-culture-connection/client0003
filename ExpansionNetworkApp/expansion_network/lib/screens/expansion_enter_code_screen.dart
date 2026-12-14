import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../services/expansion_session_service.dart';
import '../theme/expansion_redesign.dart';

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
    if (!(_formKey.currentState?.validate() ?? false)) {
      // The code box shows its error state; the message sits under it.
      setState(() => _error = 'Enter your invite code.');
      return;
    }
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
    // Redesign mockup › VIEWS.code: spacer, centred wordmark, "Invite only"
    // eyebrow, headline + body, the code box, then the two block pills.
    return XrPage(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (signingUp)
                const SizedBox(height: 40)
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: XrIconButton(icon: 'back', tooltip: 'Back to the MORTARVERSE', onTap: _back),
                ),
              Text('EXPANSION', textAlign: TextAlign.center, style: Xr.wordmark.copyWith(letterSpacing: 6)),
              const SizedBox(height: 28),
              const Center(child: XrEyebrow('Invite only', dot: true, center: true)),
              const SizedBox(height: 12),
              const Text('Enter your\ninvite code', textAlign: TextAlign.center, style: Xr.headline),
              const SizedBox(height: 10),
              const Text(
                'Expansion is the members-only network for MORTAR alumni. Your code came from MORTAR.',
                textAlign: TextAlign.center,
                style: Xr.bodyText,
              ),
              const SizedBox(height: 34),
              _CodeBox(controller: _code, enabled: !_busy, error: _error != null, onSubmitted: _submit),
              const SizedBox(height: 14),
              if (email.isNotEmpty)
                Text('Code is linked to $email', textAlign: TextAlign.center, style: Xr.caption),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: Xr.bodyText.copyWith(color: Xr.accentText),
                ),
              ],
              const SizedBox(height: 22),
              XrPill(
                label: signingUp ? 'Continue' : 'Unlock Expansion Network',
                block: true,
                busy: _busy,
                onPressed: _busy ? null : _submit,
              ),
              const SizedBox(height: 10),
              XrPill(
                label: 'I don’t have a code',
                kind: XrPillKind.ghost,
                block: true,
                onPressed: _busy ? null : _noCode,
              ),
              if (signingUp) ...[
                const SizedBox(height: 14),
                Center(
                  child: TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: Xr.muted,
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: _busy ? null : _signOut,
                    child: const Text(
                      'Wrong email? Sign out',
                      style: TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The invite-code entry in the mockup's `.codebox` spirit: a panel-surface
/// box (radius 15, 58 tall, 22/600 characters) whose border turns accent with
/// a 3px accent ring while focused. Real codes are 10 characters, so this is
/// one field rather than the mockup's six boxes.
class _CodeBox extends StatefulWidget {
  const _CodeBox({required this.controller, required this.enabled, required this.onSubmitted, this.error = false});

  final TextEditingController controller;
  final bool enabled;

  /// The last submit failed — alert-coloured border until refocused.
  final bool error;
  final VoidCallback onSubmitted;

  @override
  State<_CodeBox> createState() => _CodeBoxState();
}

class _CodeBoxState extends State<_CodeBox> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final focused = _focus.hasFocus;
    final border = focused ? Xr.accent : widget.error ? Xr.alert : Xr.panelBorder;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      height: 58,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: Xr.panel,
        borderRadius: BorderRadius.circular(Xr.rCtl),
        border: Border.all(color: border),
        // .codebox span.cur — box-shadow: 0 0 0 3px rgba(228,26,40,.25)
        boxShadow: focused ? const [BoxShadow(color: Color(0x40E41A28), spreadRadius: 3)] : const [],
      ),
      child: Semantics(
      label: 'Invite code',
      textField: true,
      child: TextFormField(
        controller: widget.controller,
        focusNode: _focus,
        enabled: widget.enabled,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.characters,
        textAlign: TextAlign.center,
        textInputAction: TextInputAction.done,
        onFieldSubmitted: (_) => widget.onSubmitted(),
        cursorColor: Xr.accent,
        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter your code' : null,
        style: const TextStyle(fontFamily: Xr.font, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 4, color: Colors.white),
        decoration: InputDecoration(
          hintText: 'Invite code',
          hintStyle: const TextStyle(fontFamily: Xr.font, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1, color: Color(0x40FFFFFF)),
          filled: false,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          // The screen shows the message under the box in accent text.
          errorStyle: const TextStyle(fontSize: 0, height: 0),
        ),
      ),
      ),
    );
  }
}
