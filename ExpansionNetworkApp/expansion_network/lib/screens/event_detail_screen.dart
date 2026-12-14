import 'dart:async';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../services/events_repository.dart';
import '../services/stripe_checkout_service.dart';
import '../theme/expansion_redesign.dart';
import '../utils/event_calendar_prompt.dart';
import '../widgets/event_list_row.dart';
import '../widgets/event_poster_byline.dart';
import '../widgets/event_rsvp_attendee_tile.dart';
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
    // Keep showing the event while it reloads (after an RSVP or a pull to
    // refresh); the spinner page is only for the first load.
    final ev = _error == null ? e : null;

    if (ev == null) {
      // Loading / error / not found: plain page with the back bar.
      return XrPage(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XrBackBar(onBack: _goBack),
              if (_loading)
                const Expanded(child: XrLoading())
              else if (_error != null)
                XrEmpty(_error!)
              else
                const SizedBox.shrink(),
            ],
          ),
        ),
      );
    }

    final top = MediaQuery.paddingOf(context).top;
    // Cover-photo detail: the cover bleeds under the status bar, so this
    // builds the field + dock itself instead of using XrPage's safe area.
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          const Positioned.fill(child: XrField()),
          RefreshIndicator(
            color: Xr.accent,
            onRefresh: _load,
            edgeOffset: top,
            child: _body(context, ev, uid),
          ),
          // Deep links / stack replacements can land here with nothing to
          // pop — the back button falls back to the events list.
          Positioned(
            top: top + Xr.viewTop,
            left: Xr.gutter,
            child: XrIconButton(icon: 'back', tooltip: 'Back to events', onTap: _goBack),
          ),
          Positioned(left: 0, right: 0, bottom: 0, child: XrDock(child: _dock(ev, uid))),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, CommunityEvent e, String? uid) {
    final eyebrow = [
      if (e.isMortarHostedEvent) 'Hosted by MORTAR' else e.eventType,
      if (e.resolvedTicketPriceCents > 0)
        '\$${(e.resolvedTicketPriceCents / 100).toStringAsFixed(2)} to register',
    ].where((s) => s.trim().isNotEmpty).join(' · ');
    final registered = uid != null && e.isRegistered(uid);
    final spots = (e.totalSpots != null && e.totalSpots! > 0)
        ? '${e.availableSpots ?? 0} spots left of ${e.totalSpots}'
        : null;
    final hasWhere = e.location.trim().isNotEmpty;

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      children: [
        XrCover(
          imageUrl: e.imageUrl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (eyebrow.isNotEmpty) XrEyebrow(eyebrow, color: Colors.white),
              const SizedBox(height: 8),
              Text(e.title, style: Xr.headline),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!e.isPublished) ...[
                const SizedBox(height: 16),
                XrChip(
                  child: Text(
                    e.approvalStatus == 'pending'
                        ? 'This submission is under review in Digital Curriculum. It is not on the public feed yet.'
                        : e.approvalStatus == 'rejected'
                            ? 'This event was not published.${e.rejectionReason != null && e.rejectionReason!.isNotEmpty ? ' ${e.rejectionReason}' : ''}'
                            : 'This event is not published.',
                    style: Xr.bodyText,
                  ),
                ),
              ],
              // The calendar helper is offered after registering; registered
              // members can also reach it here.
              if (registered && e.date != null) ...[
                const SizedBox(height: 16),
                Row(
                  children: [
                    XrPill(
                      label: 'Add to calendar',
                      icon: 'cal',
                      kind: XrPillKind.ghost,
                      small: true,
                      onPressed: () => showPostRegisterCalendarSheet(context, e),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              XrInfoCard(
                rows: [
                  XrInfoRow(
                    icon: 'cal',
                    title: e.date == null ? 'Date TBD' : _longDate(e.date!),
                    subtitle: e.time.trim(),
                  ),
                  if (hasWhere)
                    XrInfoRow(icon: 'pin', title: e.location.trim(), subtitle: e.eventType.trim()),
                  XrInfoRow(
                    icon: 'users',
                    title: '${e.registeredCount} going',
                    subtitle: spots,
                    last: true,
                    extra: e.registeredCount > 0
                        ? Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: EventGoingAvatars(userIds: e.registeredUsers, max: 5),
                          )
                        : null,
                  ),
                ],
              ),
              if (e.details.trim().isNotEmpty) ...[
                const XrSerifCap('About'),
                Text(e.details, style: Xr.bodyText),
              ],
              if (e.isMortarHostedEvent || e.showsMemberPoster) ...[
                const XrSerifCap('Hosts'),
                if (e.showsMemberPoster)
                  EventPosterByline(userId: e.createdBy!)
                else
                  const XrChip(
                    child: EventHostChipRow(
                      avatar: XrAvatar(name: 'MORTAR', seed: 'mortar', size: XrAvatarSize.sm),
                      name: 'MORTAR',
                    ),
                  ),
              ],
              XrSerifCap('RSVPs · ${e.registeredCount} going'),
              if (e.registeredUsers.isEmpty)
                const Text('No RSVPs yet. Be the first to register.', style: Xr.bodyText)
              else
                for (var i = 0; i < e.registeredUsers.length; i++)
                  EventRsvpAttendeeTile(
                    userId: e.registeredUsers[i],
                    last: i == e.registeredUsers.length - 1,
                  ),
              const SizedBox(height: 130),
            ],
          ),
        ),
      ],
    );
  }

  static String _longDate(DateTime d) {
    const w = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final year = d.year != DateTime.now().year ? ', ${d.year}' : '';
    return '${w[d.weekday - 1]}, ${m[d.month - 1]} ${d.day}$year';
  }

  /// The `.dock`: the mockup's `.rsvp` bar carrying the app's real
  /// Register / Unregister, or swipe-to-pay for paid events.
  Widget _dock(CommunityEvent e, String? u) {
    if (u != null &&
        !e.isRegistered(u) &&
        !e.isFull &&
        e.isPublished &&
        e.resolvedTicketPriceCents > 0) {
      return SwipeToPayButton(
        priceCents: e.resolvedTicketPriceCents,
        busy: _busy,
        onConfirmed: () => _toggleRegister(e),
      );
    }
    if (u != null && e.isRegistered(u)) {
      // Already registered: say so plainly, with cancelling as the other half.
      return _RsvpBar(
        busy: _busy,
        buttons: [
          const _RsvpButton(icon: 'check', label: "You're registered", on: true),
          _RsvpButton(
            icon: 'x',
            label: 'Cancel RSVP',
            onTap: _busy ? null : () => _toggleRegister(e),
          ),
        ],
      );
    }
    return _RsvpBar(
      busy: _busy,
      buttons: [
        _RsvpButton(
          icon: 'check',
          label: e.isFull ? 'Event full' : 'Register',
          onTap: (!e.isPublished || _busy || u == null || e.isFull) ? null : () => _toggleRegister(e),
        ),
      ],
    );
  }
}

/// `.rsvp` — rounded glass bar of equal buttons divided by hairlines.
class _RsvpBar extends StatelessWidget {
  const _RsvpBar({required this.buttons, this.busy = false});
  final List<_RsvpButton> buttons;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(22);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xD914080A),
            borderRadius: r,
            border: Border.all(color: Xr.panelBorder),
          ),
          child: busy
              ? const SizedBox(height: 62, child: XrLoading(padding: EdgeInsets.zero))
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < buttons.length; i++)
                        Expanded(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: i == buttons.length - 1
                                  ? null
                                  : const Border(right: BorderSide(color: Color(0x1FFFFFFF))),
                            ),
                            child: buttons[i],
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _RsvpButton extends StatelessWidget {
  const _RsvpButton({required this.icon, required this.label, this.onTap, this.on = false});
  final String icon;
  final String label;
  final VoidCallback? onTap;

  /// `.rsvp button.on` — accent fill (the current state).
  final bool on;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null || on;
    return Semantics(
      button: onTap != null,
      selected: on,
      child: Material(
        color: on ? Xr.accent : Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Opacity(
            opacity: enabled ? 1 : .4,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  XrIcon(icon, size: 18, color: Colors.white),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
