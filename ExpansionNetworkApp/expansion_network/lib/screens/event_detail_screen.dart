import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../services/stripe_checkout_service.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/event_calendar_prompt.dart';
import '../utils/relative_time.dart';
import '../widgets/event_poster_byline.dart';
import '../widgets/event_rsvp_attendee_tile.dart';
import '../widgets/event_source_badge.dart';
import '../widgets/swipe_to_pay_button.dart';

class EventDetailScreen extends StatefulWidget {
  const EventDetailScreen({super.key, required this.eventId});

  final String eventId;

  @override
  State<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends State<EventDetailScreen>
    with WidgetsBindingObserver {
  final _events = EventsRepository();
  final _stripeCheckout = StripeCheckoutService();
  bool _loading = true;
  bool _busy = false;
  bool _awaitingCheckoutReturn = false;
  CommunityEvent? _event;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log(
          'event_detail_screen_started',
          entityId: widget.eventId,
          sourceScreen: 'event_detail',
        ),
      );
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingCheckoutReturn) {
      _awaitingCheckoutReturn = false;
      _handleCheckoutReturn();
    }
  }

  Future<void> _handleCheckoutReturn() async {
    setState(() => _busy = true);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    try {
      // Registration is fulfilled server-side by the Stripe webhook, which can lag the
      // app's return from checkout. Poll a few times (breaking as soon as it lands) so the
      // user doesn't see a stale "not registered" state immediately after paying.
      const attempts = 5;
      const gap = Duration(milliseconds: 1500);
      var registered = false;
      for (var i = 0; i < attempts; i++) {
        final e = await _events.getEvent(widget.eventId);
        if (!mounted) return;
        setState(() => _event = e);
        if (e != null && uid != null && e.isRegistered(uid)) {
          registered = true;
          break;
        }
        if (i < attempts - 1) {
          await Future<void>.delayed(gap);
          if (!mounted) return;
        }
      }

      if (!mounted) return;
      final ev = _event;
      if (registered && ev != null) {
        unawaited(
          ExpansionAnalytics.log(
            'event_registered',
            entityId: widget.eventId,
            sourceScreen: 'event_detail',
          ),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("You're registered for this event.")),
        );
        if (ev.date != null && mounted) {
          await showPostRegisterCalendarSheet(context, ev);
        }
      } else {
        // We can't tell from the app alone whether the user paid or cancelled, so the
        // message stays conditional rather than falsely confirming a payment.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            duration: Duration(seconds: 6),
            content: Text(
              'Finishing up — if you completed checkout, your spot will appear '
              'shortly. Pull down to refresh in a moment.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final e = await _events.getEvent(widget.eventId);
      if (!mounted) return;
      setState(() {
        _event = e;
        _loading = false;
        if (e == null) _error = 'Event not found.';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _toggleRegister(CommunityEvent e) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final wasRegistered = e.isRegistered(uid);
    if (!wasRegistered) {
      // Never awaited: an analytics write that can't reach the server must
      // not block the RSVP ("RSVP just spinning").
      unawaited(ExpansionAnalytics.log(
        'event_register_clicked',
        entityId: widget.eventId,
        sourceScreen: 'event_detail',
      ));
    }
    setState(() => _busy = true);
    try {
      if (wasRegistered) {
        // Registration runs in a Firestore transaction, which needs the
        // server; cap the wait so a dead connection can't spin forever.
        await _events.unregister(widget.eventId).timeout(const Duration(seconds: 15));
      } else if (e.resolvedTicketPriceCents > 0) {
        _awaitingCheckoutReturn = true;
        await _stripeCheckout.checkoutEventTicket(
          context: context,
          eventId: widget.eventId,
        );
        if (mounted) setState(() => _busy = false);
        return;
      } else {
        await _events.register(widget.eventId).timeout(const Duration(seconds: 15));
      }
      await _load();
      if (!mounted) return;
      final evAfter = _event;
      if (evAfter != null) {
        if (!wasRegistered && evAfter.isRegistered(uid)) {
          unawaited(ExpansionAnalytics.log(
            'event_registered',
            entityId: widget.eventId,
            sourceScreen: 'event_detail',
          ));
        }
        if (wasRegistered && !evAfter.isRegistered(uid)) {
          unawaited(ExpansionAnalytics.log(
            'event_unregistered',
            entityId: widget.eventId,
            sourceScreen: 'event_detail',
          ));
        }
      }
      if (!wasRegistered) {
        final ev = _event;
        if (ev != null && ev.date != null && ev.isRegistered(uid) && mounted) {
          await showPostRegisterCalendarSheet(context, ev);
        }
      }
    } on TimeoutException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('That took too long — check your connection and try again.'),
          ),
        );
      }
    } catch (err) {
      unawaited(
        ExpansionAnalytics.log(
          'event_register_failed',
          entityId: widget.eventId,
          sourceScreen: 'event_detail',
          extra: ExpansionAnalytics.errorExtras(err, code: 'toggle_register'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _goBack() => context.canPop() ? context.pop() : context.go('/events');

  @override
  Widget build(BuildContext context) {
    final e = _event;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final u = uid;
    final ev = (!_loading && _error == null) ? e : null;
    final heroUrl = ev?.imageUrl;
    final topInset = MediaQuery.paddingOf(context).top;

    // Deep links / stack replacements can land here with nothing to pop —
    // the back button falls back to the events list.
    final back = _CircleBack(onTap: _goBack);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            children: [
              if (heroUrl != null && heroUrl.isNotEmpty)
                // AppEventDetail hero: 300px photo, black round back button.
                SizedBox(
                  height: 300,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CachedNetworkImage(
                        imageUrl: heroUrl,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(color: Ex.slot),
                        errorWidget: (_, __, ___) => Container(
                          color: Ex.slot,
                          alignment: Alignment.center,
                          child: const Icon(Icons.event, size: 48, color: Ex.muted),
                        ),
                      ),
                      Positioned(top: topInset + 5, left: 12, child: back),
                    ],
                  ),
                )
              else
                Padding(
                  padding: EdgeInsets.fromLTRB(12, topInset + 5, 12, 0),
                  child: Align(alignment: Alignment.centerLeft, child: back),
                ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: Ex.red))
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(_error!, style: Ex.lede, textAlign: TextAlign.center),
                            ),
                          )
                        : e == null
                            ? const SizedBox.shrink()
                            : _body(context, e),
              ),
              if (ev != null) _actionBar(ev, u),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, CommunityEvent e) {
    final eyebrow = [
      e.eventType,
      if (e.resolvedTicketPriceCents > 0)
        '\$${(e.resolvedTicketPriceCents / 100).toStringAsFixed(2)} to register',
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    final when = [
      if (e.date != null) formatEventDate(e.date),
      e.time,
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    final going = [
      '${e.registeredCount} registered',
      if (e.totalSpots != null && e.totalSpots! > 0)
        '${e.availableSpots ?? 0} spots left of ${e.totalSpots}',
    ].join(' · ');

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        if (!e.isPublished) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Ex.slot,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Ex.hairline),
            ),
            child: Text(
              e.approvalStatus == 'pending'
                  ? 'This submission is under review in Digital Curriculum. It is not on the public feed yet.'
                  : e.approvalStatus == 'rejected'
                      ? 'This event was not published.${e.rejectionReason != null && e.rejectionReason!.isNotEmpty ? ' ${e.rejectionReason}' : ''}'
                      : 'This event is not published.',
              style: Ex.meta,
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (eyebrow.isNotEmpty) ExEyebrow(eyebrow),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(e.title, style: _title)),
            if (e.isMortarHostedEvent) ...[
              const SizedBox(width: 10),
              const MortarOfficialVerifiedSeal(size: 26),
            ],
          ],
        ),
        if (e.isMortarHostedEvent) ...[
          const SizedBox(height: 10),
          EventSourceBadges(event: e),
        ],
        if (e.showsMemberPoster) ...[
          const SizedBox(height: 12),
          EventPosterByline(userId: e.createdBy!, dense: false),
        ],
        const SizedBox(height: 16),
        if (when.isNotEmpty) Text(when, style: _body13.copyWith(fontWeight: FontWeight.w700)),
        if (e.location.trim().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(e.location, style: _body13.copyWith(color: Ex.muted)),
        ],
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: const BoxDecoration(
            border: Border(
              top: BorderSide(color: Ex.rule),
              bottom: BorderSide(color: Ex.rule),
            ),
          ),
          child: Text(
            going,
            style: _body13.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 22),
        const Text('DETAILS', style: _sectionLabel),
        const SizedBox(height: 12),
        Text(e.details, style: _body13.copyWith(height: 1.5)),
        const SizedBox(height: 22),
        Text('RSVPS · ${e.registeredCount} GOING', style: _sectionLabel),
        const SizedBox(height: 12),
        if (e.registeredUsers.isEmpty)
          Text('No RSVPs yet. Be the first to register.', style: _body13.copyWith(color: Ex.muted))
        else
          ...e.registeredUsers.map(
            (id) => EventRsvpAttendeeTile(userId: id),
          ),
      ],
    );
  }

  /// Pinned bottom bar (AppEventDetail): `rgba(0,0,0,.92)`, 1px top rule,
  /// 14/20/30 padding, 50px pills.
  Widget _actionBar(CommunityEvent e, String? u) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final Widget content;
    if (u != null &&
        !e.isRegistered(u) &&
        !e.isFull &&
        e.isPublished &&
        e.resolvedTicketPriceCents > 0) {
      content = SwipeToPayButton(
        priceCents: e.resolvedTicketPriceCents,
        busy: _busy,
        onConfirmed: () => _toggleRegister(e),
      );
    } else if (u != null && e.isRegistered(u)) {
      // Already registered: say so plainly instead of re-offering the RSVP
      // button, with cancelling demoted to a secondary action.
      content = Row(
        children: [
          Expanded(
            child: ExPill(
              label: 'Cancel RSVP',
              kind: ExPillKind.outline,
              height: 50,
              busy: _busy,
              onPressed: _busy ? null : () => _toggleRegister(e),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: const ShapeDecoration(
                shape: StadiumBorder(side: BorderSide(color: Ex.gold)),
              ),
              child: Text(
                "YOU'RE REGISTERED",
                style: Ex.pill.copyWith(color: Ex.gold),
              ),
            ),
          ),
        ],
      );
    } else {
      content = ExPill(
        label: e.isFull ? 'Event full' : 'Register',
        kind: ExPillKind.gold,
        height: 50,
        busy: _busy,
        onPressed: (!e.isPublished || _busy || u == null || e.isFull)
            ? null
            : () => _toggleRegister(e),
      );
    }
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, 14, 20, bottom > 16 ? bottom : 30),
      decoration: const BoxDecoration(
        color: Color(0xEB000000),
        border: Border(top: BorderSide(color: Ex.rule)),
      ),
      child: content,
    );
  }
}

/// Detail h1 — 23/600, 1.15, .01em.
const TextStyle _title = TextStyle(
  fontFamily: Cosmic.fontFamily,
  fontSize: 23,
  height: 1.15,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.23,
  color: Colors.white,
);

/// Body copy — 13px white.
const TextStyle _body13 = TextStyle(
  fontFamily: Cosmic.fontFamily,
  fontSize: 13,
  height: 1.4,
  color: Colors.white,
);

/// Section label — 11/600, .24em, uppercase, `rgba(255,255,255,.85)`.
const TextStyle _sectionLabel = TextStyle(
  fontFamily: Cosmic.fontFamily,
  fontSize: 11,
  fontWeight: FontWeight.w600,
  letterSpacing: 2.64,
  color: Color(0xD9FFFFFF),
);

/// 40px black circle with a white chevron (AppEventDetail back link).
class _CircleBack extends StatelessWidget {
  const _CircleBack({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: const Tooltip(
          message: 'Back to events',
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(Icons.chevron_left_rounded, size: 24, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
