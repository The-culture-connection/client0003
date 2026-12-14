import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../analytics/expansion_analytics.dart';
import '../services/events_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/app_theme.dart';
import '../utils/content_suspension.dart';
import '../theme/expansion_redesign.dart';

class EventCreateScreen extends StatefulWidget {
  const EventCreateScreen({super.key});

  @override
  State<EventCreateScreen> createState() => _EventCreateScreenState();
}

class _EventCreateScreenState extends State<EventCreateScreen> {
  final _title = TextEditingController();
  final _location = TextEditingController();
  final _description = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _eventsRepo = EventsRepository();
  final _imagePicker = ImagePicker();
  bool _submitting = false;
  /// `false` = in person (`In-person`), `true` = online (`Online`) — matches curriculum `event_type`.
  bool _online = false;
  DateTime? _eventDate;
  TimeOfDay? _eventTime;
  XFile? _pickedFlyer;
  static const int _maxFlyerBytes = 10 * 1024 * 1024;
  bool _contentSuspended = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log('event_create_screen_started', sourceScreen: 'event_create'),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || !mounted) return;
      final s = await UserProfileRepository().isContentSuspended(uid);
      if (mounted) setState(() => _contentSuspended = s);
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _description.dispose();
    super.dispose();
  }

  String _formatTime(BuildContext context, TimeOfDay t) {
    return t.format(context);
  }

  /// Calendar day at local midnight (no time component).
  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// First day tappable in the picker: today + 4 calendar days (today and the next three days are disabled).
  static DateTime _firstSelectableEventDate() {
    final today = _dateOnly(DateTime.now());
    return today.add(const Duration(days: 4));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final firstSelectable = _firstSelectableEventDate();
    final lastSelectable = DateTime(now.year + 5, 12, 31);
    DateTime initial = firstSelectable;
    if (_eventDate != null) {
      final chosen = _dateOnly(_eventDate!);
      if (!chosen.isBefore(firstSelectable) && !chosen.isAfter(lastSelectable)) {
        initial = chosen;
      }
    }
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstSelectable,
      lastDate: lastSelectable,
      builder: (context, child) {
        final base = Theme.of(context);
        return Theme(
          data: base.copyWith(
            colorScheme: base.colorScheme.copyWith(primary: AppColors.primary),
          ),
          child: child!,
        );
      },
    );
    if (d != null) setState(() => _eventDate = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _eventTime ?? TimeOfDay.now(),
      builder: (context, child) {
        final base = Theme.of(context);
        return Theme(
          data: base.copyWith(
            colorScheme: base.colorScheme.copyWith(primary: AppColors.primary),
          ),
          child: child!,
        );
      },
    );
    if (t != null) setState(() => _eventTime = t);
  }

  Future<void> _pickFlyer() async {
    try {
      final x = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1920,
        imageQuality: 85,
      );
      if (x == null) return;
      final len = await x.length();
      if (len > _maxFlyerBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Image must be 10MB or smaller.')),
          );
        }
        return;
      }
      setState(() => _pickedFlyer = x);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo library: $e')),
        );
      }
    }
  }

  Future<String?> _uploadFlyerToStorage() async {
    final x = _pickedFlyer;
    if (x == null) return null;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Not signed in');

    final safeName = x.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final objectName = '${DateTime.now().millisecondsSinceEpoch}_$safeName';
    final ref = FirebaseStorage.instance.ref().child('events/member_uploads/$uid/$objectName');

    final bytes = await x.readAsBytes();
    if (bytes.length > _maxFlyerBytes) {
      throw StateError('Image must be 10MB or smaller.');
    }

    final contentType = _guessImageContentType(safeName);
    await ref.putData(bytes, SettableMetadata(contentType: contentType));
    return ref.getDownloadURL();
  }

  static String _guessImageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final time = _eventTime;
    if (time == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pick a time.')));
      return;
    }
    final date = _eventDate;
    if (date == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pick the event date.')),
      );
      return;
    }
    final startLocal = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    final minStart = DateTime.now().add(const Duration(hours: 72));
    if (!startLocal.isAfter(minStart)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Events must start at least 72 hours from now.'),
        ),
      );
      return;
    }
    final timeStr = _formatTime(context, time);

    await ExpansionAnalytics.log('event_create_submitted', sourceScreen: 'event_create');
    setState(() => _submitting = true);
    try {
      String? imageUrl;
      if (_pickedFlyer != null) {
        imageUrl = await _uploadFlyerToStorage();
      }
      await _eventsRepo.submitUserEventForApproval(
        title: _title.text.trim(),
        date: date,
        time: timeStr,
        location: _location.text.trim(),
        details: _description.text.trim(),
        eventType: _online ? 'Online' : 'In-person',
        imageUrl: imageUrl,
      );
      await ExpansionAnalytics.log('event_create_succeeded', sourceScreen: 'event_create');
      if (!mounted) return;
      showXrToast(context, 'Submitted. You’ll see it on Events once it’s reviewed in Digital Curriculum.');
      context.go('/feed');
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'event_create_failed',
          sourceScreen: 'event_create',
          extra: ExpansionAnalytics.errorExtras(e, code: 'submit_user_event'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_contentSuspended) {
      return XrPage(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              XrBackBar(title: 'Create event', backIcon: 'x', onBack: () => context.pop()),
              const XrEmpty(kContentSuspendedUserMessage),
            ],
          ),
        ),
      );
    }

    final dateLabel = _eventDate == null
        ? 'Pick date'
        : MaterialLocalizations.of(context).formatMediumDate(_eventDate!);
    final timeLabel = _eventTime == null ? 'Pick time' : _formatTime(context, _eventTime!);
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return XrPage(
      child: Form(
        key: _formKey,
        child: ListView(
          padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40 + bottomInset),
          children: [
            XrBackBar(title: 'Create event', backIcon: 'x', onBack: () => context.pop()),
            const Text('Let’s create your event', style: TextStyle(fontFamily: Xr.font, fontSize: 24, height: 1.15, fontWeight: FontWeight.w600, color: Colors.white)),
            const SizedBox(height: 6),
            const Text(
              '* Required. Your event is reviewed in Digital Curriculum and visible to all members once published.',
              style: Xr.captionPlain,
            ),
            const XrLabel('Event title *'),
            XrInput(
              controller: _title,
              hint: 'Event title',
              validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
            ),
            const XrLabel('Date & time *'),
            Row(
              children: [
                Expanded(child: _PickerBox(icon: 'cal', label: dateLabel, empty: _eventDate == null, onTap: _pickDate)),
                const SizedBox(width: 10),
                Expanded(child: _PickerBox(icon: 'clock', label: timeLabel, empty: _eventTime == null, onTap: _pickTime)),
              ],
            ),
            const SizedBox(height: 7),
            const Text('Events must start at least 72 hours from now.', style: Xr.captionPlain),
            const XrLabel('Format'),
            XrSegments(
              labels: const ['In person', 'Online'],
              index: _online ? 1 : 0,
              onSelect: (i) => setState(() => _online = i == 1),
            ),
            XrLabel(_online ? 'Link or how to join *' : 'Location *'),
            XrInput(
              key: ValueKey(_online),
              controller: _location,
              hint: _online ? 'e.g. Zoom link, Google Meet, or platform name' : 'Address or venue',
              validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
            ),
            const XrLabel('Description *'),
            XrTextArea(
              controller: _description,
              hint: 'What should members know?',
              validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
            ),
            const XrLabel('Flyer'),
            XrChip(
              onTap: _submitting ? null : _pickFlyer,
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  const XrIcon('image', size: 28, color: Xr.muted),
                  const SizedBox(height: 8),
                  Text(
                    _pickedFlyer == null ? 'Tap to add a flyer (optional)' : _pickedFlyer!.name,
                    textAlign: TextAlign.center,
                    style: Xr.strongSmall.copyWith(fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  const Text('PNG, JPG up to 10MB', style: Xr.captionPlain),
                  if (_pickedFlyer != null) ...[
                    const SizedBox(height: 12),
                    XrPill(
                      label: 'Remove image',
                      kind: XrPillKind.ghost,
                      small: true,
                      onPressed: _submitting ? null : () => setState(() => _pickedFlyer = null),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 26),
            XrPill(
              label: 'Submit for approval',
              block: true,
              busy: _submitting,
              onPressed: _submitting ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}

/// A tap-to-pick field drawn as an `.inp` (date / time pickers).
class _PickerBox extends StatelessWidget {
  const _PickerBox({required this.icon, required this.label, required this.empty, required this.onTap});
  final String icon;
  final String label;
  final bool empty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rCtl);
    return Semantics(
      button: true,
      label: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: const Color(0x0DFFFFFF), borderRadius: r, border: Border.all(color: const Color(0x2EFFFFFF))),
            child: Row(
              children: [
                XrIcon(icon, size: 16, color: empty ? Xr.muted : Xr.accentText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: empty ? Xr.input.copyWith(fontWeight: FontWeight.w300, color: Xr.muted) : Xr.input,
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
