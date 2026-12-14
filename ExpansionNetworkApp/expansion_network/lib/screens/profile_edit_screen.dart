import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../constants/app_links.dart';
import '../data/curriculum_onboarding_data.dart';
import '../utils/safe_launch_url.dart';
import '../profile/profile_edit_sections.dart';
import '../services/user_profile_repository.dart';
import '../widgets/expansion_back.dart';
import '../theme/expansion_redesign.dart';

/// Edit all curriculum profile fields; loads/saves `users/{uid}`.
class ProfileEditScreen extends StatefulWidget {
  const ProfileEditScreen({super.key});

  @override
  State<ProfileEditScreen> createState() => _ProfileEditScreenState();
}

class _ProfileEditScreenState extends State<ProfileEditScreen> {
  final _repo = UserProfileRepository();
  final _scrollController = ScrollController();

  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _cohortId = TextEditingController();
  final _bio = TextEditingController();
  final _profession = TextEditingController();
  final _company = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _linkedin = TextEditingController();
  final _portfolio = TextEditingController();
  final _instagram = TextEditingController();
  final _facebook = TextEditingController();
  final _tiktok = TextEditingController();

  bool _notInCohort = false;
  final Set<String> _selectedGoals = {};
  final Set<String> _confidentSkills = {};
  final Set<String> _desiredSkills = {};
  String? _expandedOfferedCategoryTitle;
  String? _expandedSeekingCategoryTitle;
  String? _selectedIndustry;

  int _flexibility = 5;
  int _weeklyHours = 40;
  int _ownership = 5;

  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _photoUrl;
  bool _uploadingPhoto = false;

  final _picker = ImagePicker();
  static const int _maxImageBytes = 10 * 1024 * 1024;

  final _keyIdentity = GlobalKey();
  final _keyGoals = GlobalKey();
  final _keyConfident = GlobalKey();
  final _keyDesired = GlobalKey();
  final _keyIndustry = GlobalKey();
  final _keyWork = GlobalKey();
  final _keyLinks = GlobalKey();

  static const _minSkills = 3;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    try {
      final data = await _repo.getUserDoc(uid);
      if (!mounted) return;
      if (data == null) {
        setState(() {
          _loading = false;
          _error = 'No profile found.';
        });
        return;
      }
      _applyData(data);
      setState(() => _loading = false);
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToQuerySection());
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _applyData(Map<String, dynamic> d) {
    _firstName.text = _s(d['first_name']) ?? _s(d['firstName']) ?? '';
    _lastName.text = _s(d['last_name']) ?? _s(d['lastName']) ?? '';
    _city.text = _s(d['city']) ?? '';
    _state.text = _s(d['state']) ?? '';
    _bio.text = _s(d['bio']) ?? '';
    _profession.text = _s(d['profession']) ?? '';
    _company.text = _s(d['company_name']) ?? '';
    _notInCohort = d['not_in_cohort'] == true;
    _cohortId.text = _s(d['cohort_id']) ?? '';

    _selectedGoals
      ..clear()
      ..addAll(_stringList(d['business_goals']));
    _confidentSkills
      ..clear()
      ..addAll(_stringList(d['confident_skills']));
    _desiredSkills
      ..clear()
      ..addAll(_stringList(d['desired_skills']));

    _selectedIndustry = _s(d['tribe']) ?? _s(d['industry']);

    final ws = d['work_structure'];
    if (ws is Map) {
      _flexibility = _intFrom(ws['flexibility'], 5).clamp(1, 10);
      _weeklyHours = _intFrom(ws['weekly_hours'], 40).clamp(20, 80);
      _ownership = _intFrom(ws['ownership'], 5).clamp(1, 10);
    }

    final pl = d['profile_links'];
    if (pl is Map) {
      _linkedin.text = _s(pl['linkedin']) ?? '';
      _portfolio.text = _s(pl['portfolio']) ?? '';
      _instagram.text = _s(pl['instagram']) ?? '';
      _facebook.text = _s(pl['facebook']) ?? '';
      _tiktok.text = _s(pl['tiktok']) ?? '';
    }

    _photoUrl = _s(d['photo_url']);
  }

  int _intFrom(dynamic v, int fallback) {
    if (v is int) return v;
    if (v is num) return v.round();
    return fallback;
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _firstName.dispose();
    _lastName.dispose();
    _cohortId.dispose();
    _bio.dispose();
    _profession.dispose();
    _company.dispose();
    _city.dispose();
    _state.dispose();
    _linkedin.dispose();
    _portfolio.dispose();
    _instagram.dispose();
    _facebook.dispose();
    _tiktok.dispose();
    super.dispose();
  }

  bool _validateIdentity() {
    if (_firstName.text.trim().isEmpty ||
        _lastName.text.trim().isEmpty ||
        _bio.text.trim().isEmpty ||
        _profession.text.trim().isEmpty ||
        _company.text.trim().isEmpty ||
        _city.text.trim().isEmpty ||
        _state.text.trim().isEmpty) {
      _error = 'Fill in identity, location, bio, and profession.';
      return false;
    }
    if (!_notInCohort && _cohortId.text.trim().isEmpty) {
      _error = 'Enter cohort ID or choose “Not in a cohort”.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateFull() {
    if (!_validateIdentity()) return false;
    if (_selectedGoals.isEmpty) {
      _error = 'Select at least one business goal.';
      return false;
    }
    if (_confidentSkills.length < _minSkills) {
      _error = 'Select at least $_minSkills skills you are confident in.';
      return false;
    }
    if (_desiredSkills.length < _minSkills) {
      _error = 'Select at least $_minSkills skills you want to acquire.';
      return false;
    }
    if (_selectedIndustry == null || _selectedIndustry!.isEmpty) {
      _error = 'Select your tribe.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateForSection(BuildContext context) {
    final n = normalizeProfileEditSection(GoRouterState.of(context).uri.queryParameters['section']);
    if (isFullProfileEdit(n)) return _validateFull();
    switch (n) {
      case ProfileEditSections.identity:
        return _validateIdentity();
      case ProfileEditSections.goals:
        if (_selectedGoals.isEmpty) {
          _error = 'Select at least one business goal.';
          return false;
        }
        _error = null;
        return true;
      case ProfileEditSections.skillsConfident:
        if (_confidentSkills.length < _minSkills) {
          _error = 'Select at least $_minSkills skills you are confident in.';
          return false;
        }
        _error = null;
        return true;
      case ProfileEditSections.skillsDesired:
        if (_desiredSkills.length < _minSkills) {
          _error = 'Select at least $_minSkills skills you want to acquire.';
          return false;
        }
        _error = null;
        return true;
      case ProfileEditSections.industry:
        if (_selectedIndustry == null || _selectedIndustry!.isEmpty) {
          _error = 'Select your tribe.';
          return false;
        }
        _error = null;
        return true;
      case ProfileEditSections.work:
      case ProfileEditSections.links:
        _error = null;
        return true;
      default:
        return _validateFull();
    }
  }

  /// Pick a new avatar, upload it, and save `photo_url` immediately.
  ///
  /// Uses the same Android-Photo-Picker gallery pick and the same
  /// `users/{uid}/profile/` Storage path onboarding uploads to, so the
  /// existing Storage rules cover it.
  Future<void> _changePhoto() async {
    if (_saving || _uploadingPhoto) return;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final x = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 88,
      );
      if (x == null) return;
      setState(() => _uploadingPhoto = true);
      final bytes = await x.readAsBytes();
      if (bytes.length > _maxImageBytes) {
        throw StateError('Image must be 10MB or smaller.');
      }
      final safeName = x.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final objectName = 'avatar_${DateTime.now().millisecondsSinceEpoch}_$safeName';
      final ref = FirebaseStorage.instance.ref().child('users/$uid/profile/$objectName');
      await ref.putData(bytes, SettableMetadata(contentType: _guessImageContentType(safeName)));
      final url = await ref.getDownloadURL();
      await _repo.updateProfilePhotoUrl(url);
      // Best-effort mirror onto the Auth profile (matches onboarding).
      try {
        await FirebaseAuth.instance.currentUser?.updatePhotoURL(url);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _photoUrl = url);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile photo updated.')),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update photo: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  static String _guessImageContentType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }

  Future<void> _save() async {
    if (!_validateForSection(context)) {
      setState(() {});
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _repo.updateProfile(
        firstName: _firstName.text.trim(),
        lastName: _lastName.text.trim(),
        notInCohort: _notInCohort,
        cohortId: _notInCohort ? null : _cohortId.text.trim(),
        bio: _bio.text.trim(),
        profession: _profession.text.trim(),
        companyName: _company.text.trim(),
        city: _city.text.trim(),
        state: _state.text.trim(),
        businessGoals: _selectedGoals.toList(),
        confidentSkills: _confidentSkills.toList(),
        desiredSkills: _desiredSkills.toList(),
        tribe: _selectedIndustry!,
        workFlexibility: _flexibility,
        weeklyHours: _weeklyHours,
        workOwnership: _ownership,
        linkedin: _linkedin.text,
        portfolio: _portfolio.text,
        instagram: _instagram.text,
        facebook: _facebook.text,
        tiktok: _tiktok.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile saved')),
      );
      // Opened via a stack replacement (e.g. an old Mortarverse widget link)
      // there is nothing to pop — popping anyway threw the on-screen
      // "GoError: There is nothing to pop". Fall back to the Mortarverse.
      backToExpansion(context);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _scrollToQuerySection() {
    if (!mounted) return;
    final n = normalizeProfileEditSection(GoRouterState.of(context).uri.queryParameters['section']);
    if (isFullProfileEdit(n)) return;
    late final GlobalKey target;
    switch (n) {
      case ProfileEditSections.identity:
        target = _keyIdentity;
        break;
      case ProfileEditSections.goals:
        target = _keyGoals;
        break;
      case ProfileEditSections.skillsConfident:
        target = _keyConfident;
        break;
      case ProfileEditSections.skillsDesired:
        target = _keyDesired;
        break;
      case ProfileEditSections.industry:
        target = _keyIndustry;
        break;
      case ProfileEditSections.work:
        target = _keyWork;
        break;
      case ProfileEditSections.links:
        target = _keyLinks;
        break;
      default:
        return;
    }
    final ctx = target.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
        alignment: 0.05,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const XrPage(child: XrLoading());
    }
    if (_error != null && _firstName.text.isEmpty && _lastName.text.isEmpty) {
      return XrPage(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          children: [
            XrBackBar(
              title: 'Edit profile',
              onBack: () => backToExpansion(context),
            ),
            XrEmpty(_error!),
          ],
        ),
      );
    }

    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    final normalized = normalizeProfileEditSection(GoRouterState.of(context).uri.queryParameters['section']);
    final showAll = isFullProfileEdit(normalized);
    bool show(String id) => showAll || normalized == id;

    return XrPage(
      dock: XrPill(
        label: showAll ? 'Save changes' : 'Save',
        block: true,
        busy: _saving,
        onPressed: _saving ? null : _save,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            child: XrBackBar(
              title: profileEditAppBarTitle(normalized),
              onBack: () => backToExpansion(context),
              trailing: XrPill(
                label: 'Sign out',
                kind: XrPillKind.ghost,
                small: true,
                onPressed: _saving
                    ? null
                    : () async {
                        await FirebaseAuth.instance.signOut();
                        if (context.mounted) context.go('/');
                      },
              ),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 10),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                decoration: BoxDecoration(
                  color: const Color(0x29E41A28),
                  borderRadius: BorderRadius.circular(Xr.rCtl),
                  border: Border.all(color: const Color(0x73E41A28)),
                ),
                child: Text(_error!, style: const TextStyle(fontFamily: Xr.font, fontSize: 12.5, color: Colors.white)),
              ),
            ),
          Expanded(
            child: ListView(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 120),
              children: [
                if (show(ProfileEditSections.identity)) ...[
                  Center(
                    child: Semantics(
                      button: true,
                      label: 'Change profile photo',
                      child: GestureDetector(
                        onTap: (_saving || _uploadingPhoto) ? null : _changePhoto,
                        child: Stack(
                          children: [
                            XrAvatar(
                              photoUrl: _photoUrl,
                              name: '${_firstName.text} ${_lastName.text}'.trim().isEmpty
                                  ? '?'
                                  : '${_firstName.text} ${_lastName.text}'.trim(),
                              seed: FirebaseAuth.instance.currentUser?.uid,
                              size: XrAvatarSize.lg,
                            ),
                            if (_uploadingPhoto)
                              const Positioned.fill(
                                child: ClipOval(
                                  child: ColoredBox(
                                    color: Colors.black54,
                                    child: Center(
                                      child: SizedBox(
                                        width: 26,
                                        height: 26,
                                        child: CircularProgressIndicator(strokeWidth: 2.5, color: Xr.accent),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: Xr.accent,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.black, width: 2),
                                ),
                                alignment: Alignment.center,
                                child: const XrIcon('cam', size: 15, color: Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _uploadingPhoto ? 'Uploading photo…' : 'Tap the photo to change it',
                    textAlign: TextAlign.center,
                    style: Xr.captionPlain,
                  ),
                  _blockTitle(context, 'Identity & location', _keyIdentity),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _field('First name', _firstName, capitalization: TextCapitalization.words)),
                      const SizedBox(width: 12),
                      Expanded(child: _field('Last name', _lastName, capitalization: TextCapitalization.words)),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _field('City', _city, capitalization: TextCapitalization.words)),
                      const SizedBox(width: 12),
                      Expanded(child: _field('State (or metro)', _state, capitalization: TextCapitalization.words)),
                    ],
                  ),
                  const XrLabel('Cohort'),
                  IgnorePointer(
                    ignoring: _saving,
                    child: XrSegments(
                      labels: const ['I am in a cohort', 'Not in a cohort'],
                      index: _notInCohort ? 1 : 0,
                      onSelect: (i) => setState(() => _notInCohort = i == 1),
                    ),
                  ),
                  if (!_notInCohort) _field('Cohort ID', _cohortId),
                  _field('Bio', _bio, maxLines: 4),
                  _field('Profession', _profession),
                  _field('Business or Company name', _company),
                  const XrLabel('Email'),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
                    decoration: BoxDecoration(
                      color: const Color(0x05FFFFFF),
                      borderRadius: BorderRadius.circular(Xr.rCtl),
                      border: Border.all(color: Xr.hair),
                    ),
                    child: Text(email.isEmpty ? '—' : email, style: Xr.input.copyWith(color: Xr.muted)),
                  ),
                ],
                if (show(ProfileEditSections.goals)) ...[
                  _blockTitle(context, 'Business goals', _keyGoals),
                  _whyWeAsk(),
                  XrChip(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
                    child: Column(
                      children: [
                        for (var i = 0; i < kBusinessGoals.length; i++)
                          XrListRow(
                            leading: XrCheck(on: _selectedGoals.contains(kBusinessGoals[i])),
                            title: kBusinessGoals[i],
                            titleWidget: Text(kBusinessGoals[i], style: Xr.listTitle.copyWith(fontWeight: FontWeight.w400, height: 1.35)),
                            last: i == kBusinessGoals.length - 1,
                            onTap: _saving
                                ? null
                                : () => setState(() {
                                      final g = kBusinessGoals[i];
                                      if (_selectedGoals.contains(g)) {
                                        _selectedGoals.remove(g);
                                      } else {
                                        _selectedGoals.add(g);
                                      }
                                    }),
                          ),
                      ],
                    ),
                  ),
                ],
                if (show(ProfileEditSections.skillsConfident)) ...[
                  _blockTitle(context, 'Skills you’re confident in', _keyConfident),
                  _whyWeAsk(),
                  Text(
                    'Minimum $_minSkills skills · ${_confidentSkills.length} picked. Expand a category to select.',
                    style: Xr.captionPlain,
                  ),
                  const SizedBox(height: 10),
                  for (final cat in kCurriculumSkillCategories)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _XrSkillCategory(
                        category: cat,
                        expanded: _expandedOfferedCategoryTitle == cat.title,
                        selectedSkills: _confidentSkills,
                        onHeaderTap: () => setState(() {
                          _expandedOfferedCategoryTitle =
                              _expandedOfferedCategoryTitle == cat.title ? null : cat.title;
                        }),
                        onSkillToggle: (skill) => setState(() {
                          if (_confidentSkills.contains(skill)) {
                            _confidentSkills.remove(skill);
                          } else {
                            _confidentSkills.add(skill);
                          }
                        }),
                      ),
                    ),
                ],
                if (show(ProfileEditSections.skillsDesired)) ...[
                  _blockTitle(context, 'Skills you want to acquire', _keyDesired),
                  _whyWeAsk(),
                  Text(
                    'Minimum $_minSkills skills · ${_desiredSkills.length} picked.',
                    style: Xr.captionPlain,
                  ),
                  const SizedBox(height: 10),
                  for (final cat in kCurriculumSkillCategories)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _XrSkillCategory(
                        category: cat,
                        expanded: _expandedSeekingCategoryTitle == cat.title,
                        selectedSkills: _desiredSkills,
                        onHeaderTap: () => setState(() {
                          _expandedSeekingCategoryTitle =
                              _expandedSeekingCategoryTitle == cat.title ? null : cat.title;
                        }),
                        onSkillToggle: (skill) => setState(() {
                          if (_desiredSkills.contains(skill)) {
                            _desiredSkills.remove(skill);
                          } else {
                            _desiredSkills.add(skill);
                          }
                        }),
                      ),
                    ),
                ],
                if (show(ProfileEditSections.industry)) ...[
                  _blockTitle(context, 'Tribe', _keyIndustry),
                  _whyWeAsk(),
                  XrTags(
                    children: [
                      for (final ind in kIndustries)
                        Semantics(
                          selected: _selectedIndustry == ind,
                          button: true,
                          child: XrTag(
                            ind,
                            on: _selectedIndustry == ind,
                            onTap: _saving ? null : () => setState(() => _selectedIndustry = ind),
                          ),
                        ),
                    ],
                  ),
                ],
                if (show(ProfileEditSections.work)) ...[
                  _blockTitle(context, 'Ideal work structure', _keyWork),
                  _whyWeAsk(),
                  XrChip(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Xr.accent,
                        inactiveTrackColor: const Color(0x24FFFFFF),
                        thumbColor: Colors.white,
                        overlayColor: const Color(0x29E41A28),
                        activeTickMarkColor: Colors.transparent,
                        inactiveTickMarkColor: Colors.transparent,
                        trackHeight: 4,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _sliderHeader('Flexibility', flexibilityLabel(_flexibility)),
                          Slider(
                            value: _flexibility.toDouble(),
                            min: 1,
                            max: 10,
                            divisions: 9,
                            onChanged: _saving ? null : (v) => setState(() => _flexibility = v.round()),
                          ),
                          _sliderHeader('Weekly hours', '$_weeklyHours h/wk'),
                          Slider(
                            value: _weeklyHours.toDouble(),
                            min: 20,
                            max: 80,
                            divisions: 12,
                            onChanged: _saving
                                ? null
                                : (v) => setState(() => _weeklyHours = (v / 5).round() * 5),
                          ),
                          _sliderHeader('Ownership', ownershipLabel(_ownership)),
                          Slider(
                            value: _ownership.toDouble(),
                            min: 1,
                            max: 10,
                            divisions: 9,
                            onChanged: _saving ? null : (v) => setState(() => _ownership = v.round()),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (show(ProfileEditSections.links)) ...[
                  _blockTitle(context, 'Profile links', _keyLinks),
                  _field('LinkedIn URL', _linkedin, keyboardType: TextInputType.url, capitalization: TextCapitalization.none),
                  _field('Portfolio URL', _portfolio, keyboardType: TextInputType.url, capitalization: TextCapitalization.none),
                  _field('Instagram', _instagram, capitalization: TextCapitalization.none),
                  _field('Facebook', _facebook, capitalization: TextCapitalization.none),
                  _field('TikTok', _tiktok, capitalization: TextCapitalization.none),
                ],
                // Account deletion, required in-app by App Store Guideline
                // 5.1.1(v). Shown on the full profile edit only — a deep link
                // to one section ("?section=industry") is a focused task and
                // has no business offering to delete the account.
                if (showAll) _privacyPolicyLink(context),
                if (showAll) _dangerZone(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderHeader(String label, String value) {
    return Row(
      children: [
        Expanded(child: Text(label, style: Xr.strongSmall)),
        Text(value, style: Xr.captionPlain.copyWith(fontSize: 12)),
      ],
    );
  }

  /// In-app route to the published privacy policy. Google Play expects the
  /// policy to be reachable from inside the app as well as from the listing.
  Widget _privacyPolicyLink(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 28),
      child: XrListRow(
        leading: const XrIcon('lock', color: Xr.accentText),
        title: 'Privacy policy',
        trailing: const XrIcon('chev', size: 18, color: Xr.muted),
        last: true,
        onTap: () => safeLaunchExternalUrl(
          Uri.parse(AppLinks.privacyPolicy),
          messengerContext: context,
          userFailureMessage: 'Could not open the privacy policy.',
        ),
      ),
    );
  }

  /// Bottom-of-page destructive section. Deliberately understated — it opens a
  /// screen that explains the consequences and takes a typed confirmation, so
  /// this button itself does nothing irreversible.
  Widget _dangerZone(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x59E41A28)),
          borderRadius: BorderRadius.circular(Xr.rChip),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Delete account', style: Xr.strongSmall),
            const SizedBox(height: 6),
            const Text(
              'Permanently delete your MORTAR account and your data. This '
              'cannot be undone.',
              style: Xr.bodyText,
            ),
            const SizedBox(height: 14),
            XrPill(
              label: 'Delete my account',
              kind: XrPillKind.ghost,
              block: true,
              onPressed: _saving ? null : () => context.push('/profile/delete-account'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _blockTitle(BuildContext context, String title, GlobalKey key) {
    // Uppercase + tracking (XrSection). Also a deliberate fix for "the I in
    // Identity looks like another character": Poppins' bar-like capital I
    // reads fine inside an all-caps word.
    return XrSection(title, key: key);
  }

  /// One reusable line telling members why survey-style sections exist.
  Widget _whyWeAsk() {
    return const Padding(
      padding: EdgeInsets.only(bottom: 12),
      child: Text(
        'Why we ask: this helps us match you with relevant people, events, and resources.',
        style: Xr.caption,
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController c, {
    int maxLines = 1,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.sentences,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XrLabel(label),
        if (maxLines > 1)
          IgnorePointer(
            ignoring: _saving,
            child: XrTextArea(controller: c, minLines: maxLines, maxLines: maxLines + 6),
          )
        else
          XrInput(
            controller: c,
            readOnly: _saving,
            keyboardType: keyboardType ?? TextInputType.text,
            textCapitalization: capitalization,
          ),
      ],
    );
  }
}

/// Expandable skill category (same UX as onboarding: tap the header to open,
/// tap a skill to toggle) drawn as an `.chip` with `.tag` toggles.
class _XrSkillCategory extends StatelessWidget {
  const _XrSkillCategory({
    required this.category,
    required this.expanded,
    required this.selectedSkills,
    required this.onHeaderTap,
    required this.onSkillToggle,
  });

  final CurriculumSkillCategory category;
  final bool expanded;
  final Set<String> selectedSkills;
  final VoidCallback onHeaderTap;
  final void Function(String skill) onSkillToggle;

  @override
  Widget build(BuildContext context) {
    final picked = category.skills.where(selectedSkills.contains).length;
    return XrChip(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onHeaderTap,
            borderRadius: BorderRadius.circular(Xr.rChip),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (picked > 0) ...[
                          XrEyebrow('$picked picked'),
                          const SizedBox(height: 4),
                        ],
                        Text(category.title, style: Xr.listTitle),
                        const SizedBox(height: 4),
                        Text(category.description, style: Xr.listSub),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: XrIcon(expanded ? 'chevd' : 'plus', size: 20, color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: XrTags(
                children: [
                  for (final skill in category.skills)
                    Semantics(
                      selected: selectedSkills.contains(skill),
                      button: true,
                      child: XrTag(
                        skill,
                        on: selectedSkills.contains(skill),
                        icon: selectedSkills.contains(skill) ? 'check' : null,
                        onTap: () => onSkillToggle(skill),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String? _s(dynamic v) {
  if (v is String && v.trim().isNotEmpty) return v.trim();
  return null;
}

List<String> _stringList(dynamic v) {
  if (v is! List) return [];
  return v.whereType<String>().where((s) => s.trim().isNotEmpty).toList();
}
