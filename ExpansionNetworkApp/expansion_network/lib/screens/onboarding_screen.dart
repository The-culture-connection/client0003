import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../analytics/expansion_analytics.dart';
import '../auth/auth_controller.dart';
import '../data/curriculum_onboarding_data.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/curriculum_skill_category_card.dart';

/// Two-phase onboarding.
///
/// **Quick start** (all required): terms → first name + profession → business
/// goals. The minimal profile is saved at the end of it, which is enough to
/// enter the app.
///
/// **Checkpoint**: "Profile is minimally complete…" with Continue (into the app)
/// or Complete profile (into the second phase).
///
/// **Full profile**: identity + location → skills ×2 → tribe → work structure →
/// profile links — the rest of the digital-curriculum profile, saved in full on
/// the last step. Anyone who stops part-way keeps their minimal profile and is
/// reminded on the Mortarverse.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _stepIndex = 0;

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
  final _graduatedCityProgram = TextEditingController();

  bool _notInCohort = false;

  /// Sign-up already collected the name (first + last on the user doc), so
  /// the name fields are hidden. False for accounts made before that, which
  /// are still asked here.
  bool _nameFromSignUp = false;

  /// The cohort ID came from the invite, so it is shown read-only.
  bool _cohortProvisioned = false;

  final Set<String> _selectedGoals = {};
  final Set<String> _confidentSkills = {};
  final Set<String> _desiredSkills = {};

  String? _expandedOfferedCategoryTitle;
  String? _expandedSeekingCategoryTitle;

  String? _selectedTribe;

  int _flexibility = 5;
  int _weeklyHours = 40;
  int _ownership = 5;

  // Terms & email consent (step 0)
  bool _termsAccepted = false;
  bool _emailOptIn = true;

  bool _saving = false;
  String? _error;
  bool _onboardingCompletionEventSent = false;
  bool _profileSaveSucceeded = false;

  /// The quick-start profile has been written; the user can already enter.
  bool _minimalSaved = false;

  /// Pages where Continue was pressed with something missing — their empty
  /// required fields are outlined in red from then on.
  final Set<int> _attempted = {};

  final _imagePicker = ImagePicker();
  XFile? _pickedProfilePhoto;
  XFile? _pickedBusinessLogo;
  static const int _maxImageBytes = 10 * 1024 * 1024;

  static const _minSkills = 3;

  // Pages: 0=Terms, 1=Basics, 2=Goals | 3=Checkpoint | 4=Identity,
  // 5=ConfidentSkills, 6=DesiredSkills, 7=Tribe, 8=WorkStructure, 9=ProfileLinks
  static const _checkpointIndex = 3;
  static const _fullStart = 4;
  static const _pageCount = 10;
  static const _quickStepCount = _checkpointIndex;
  static const _fullStepCount = _pageCount - _fullStart;
  static const _termsVersion = '2023-07';

  static const Map<int, String> _stepKeys = {
    1: 'basics',
    2: 'goals',
    4: 'identity',
    5: 'confident_skills',
    6: 'desired_skills',
    7: 'tribe',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log('onboarding_screen_started', sourceScreen: 'onboarding'),
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final auth = context.read<AuthController>();
      final cid = auth.provisionedCohortId;
      if (cid != null && cid.isNotEmpty) {
        setState(() {
          _cohortId.text = cid;
          _notInCohort = false;
          _cohortProvisioned = true;
        });
      }
    });
    unawaited(_loadSignUpName());
  }

  Future<void> _loadSignUpName() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      final d = await UserProfileRepository().getUserDoc(uid);
      final first = (d?['first_name'] as String?)?.trim() ?? '';
      final last = (d?['last_name'] as String?)?.trim() ?? '';
      if (!mounted || first.isEmpty || last.isEmpty) return;
      setState(() {
        if (_firstName.text.trim().isEmpty) _firstName.text = first;
        if (_lastName.text.trim().isEmpty) _lastName.text = last;
        _nameFromSignUp = true;
      });
    } catch (_) {
      // Leave the fields visible; the user just types their name here.
    }
  }

  @override
  void dispose() {
    if (!_profileSaveSucceeded) {
      unawaited(
        ExpansionAnalytics.log(
          'onboarding_abandoned',
          sourceScreen: 'onboarding',
          extra: <String, Object?>{
            'step_index': _stepIndex,
            'minimal_saved': _minimalSaved,
          },
        ),
      );
    }
    _pageController.dispose();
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
    _graduatedCityProgram.dispose();
    super.dispose();
  }

  bool _needsAlumniCityProgram(BuildContext context) {
    final roles = context.read<AuthController>().expansionOnboardingRoles;
    return roles.any((r) => r == 'Alumni' || r == 'Digital Curriculum Alumni');
  }

  bool _cohortIdIsBlank() => _cohortId.text.trim().isEmpty;

  bool _validateTerms() {
    if (!_termsAccepted) {
      _error = 'You must agree to the Terms of Use to continue.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateBasics() {
    if (_firstName.text.trim().isEmpty || _profession.text.trim().isEmpty) {
      _error = 'Enter your first name and profession to continue.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateDetails(BuildContext context) {
    if (_lastName.text.trim().isEmpty ||
        _bio.text.trim().isEmpty ||
        _company.text.trim().isEmpty ||
        _city.text.trim().isEmpty ||
        _state.text.trim().isEmpty) {
      _error = 'Fill in every field marked * to continue.';
      return false;
    }
    if (!_notInCohort && _cohortIdIsBlank()) {
      _error = 'Enter your cohort ID or choose “Not in a cohort”.';
      return false;
    }
    if (_needsAlumniCityProgram(context) && _graduatedCityProgram.text.trim().isEmpty) {
      _error = 'Enter the city program you graduated from.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateGoals() {
    if (_selectedGoals.isEmpty) {
      _error = 'Select at least one goal to continue.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateConfident() {
    if (_confidentSkills.length < _minSkills) {
      _error = 'Select at least $_minSkills skills you are confident in.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateDesired() {
    if (_desiredSkills.length < _minSkills) {
      _error = 'Select at least $_minSkills skills you want to acquire.';
      return false;
    }
    _error = null;
    return true;
  }

  bool _validateTribe() {
    if (_selectedTribe == null || _selectedTribe!.isEmpty) {
      _error = 'Select your tribe to continue.';
      return false;
    }
    _error = null;
    return true;
  }

  /// Validates one page; pages with nothing required always pass.
  bool _validatePage(int i) {
    switch (i) {
      case 0:
        return _validateTerms();
      case 1:
        return _validateBasics();
      case 2:
        return _validateGoals();
      case 4:
        return _validateDetails(context);
      case 5:
        return _validateConfident();
      case 6:
        return _validateDesired();
      case 7:
        return _validateTribe();
      default:
        _error = null;
        return true;
    }
  }

  bool _showFieldErrors() => _attempted.contains(_stepIndex);

  void _goTo(int index) {
    setState(() {
      _error = null;
      _stepIndex = index;
    });
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _nextStep() async {
    if (_saving) return;
    if (!_validatePage(_stepIndex)) {
      _attempted.add(_stepIndex);
      final key = _stepKeys[_stepIndex];
      if (key != null) {
        unawaited(
          ExpansionAnalytics.log(
            'onboarding_step_validation_failed',
            sourceScreen: 'onboarding',
            extra: <String, Object?>{'step_key': key},
          ),
        );
      }
      setState(() {});
      return;
    }
    if (_stepIndex == _checkpointIndex - 1) {
      await _saveMinimal();
      return;
    }
    _goTo(_stepIndex + 1);
  }

  void _previousStep() {
    if (_stepIndex == 0 || _stepIndex == _checkpointIndex) return;
    _goTo(_stepIndex - 1);
  }

  /// End of quick start: writes the minimal profile, then shows the checkpoint.
  Future<void> _saveMinimal() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    unawaited(ExpansionAnalytics.log('onboarding_minimal_save_submitted', sourceScreen: 'onboarding'));
    try {
      // Empty roles are expected for open sign-up / Conference-only accounts —
      // see the note in [_saveFull].
      final roles = context.read<AuthController>().expansionOnboardingRoles;
      await UserProfileRepository().saveMinimalProfile(
        roles: roles,
        firstName: _firstName.text.trim(),
        profession: _profession.text.trim(),
        businessGoals: _selectedGoals.toList(),
        emailOptIn: _emailOptIn,
        termsVersion: _termsVersion,
      );
      if (!mounted) return;
      _minimalSaved = true;
      _goTo(_checkpointIndex);
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'onboarding_save_failed',
          sourceScreen: 'onboarding',
          extra: ExpansionAnalytics.errorExtras(e, code: 'save_minimal_profile'),
        ),
      );
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Leaves onboarding for the app. [level] is `minimal` or `full`.
  Future<void> _finish(String level) async {
    if (!_onboardingCompletionEventSent) {
      _onboardingCompletionEventSent = true;
      await ExpansionAnalytics.log(
        'onboarding_completed',
        entityId: FirebaseAuth.instance.currentUser?.uid,
        sourceScreen: 'onboarding',
        extra: <String, Object?>{'profile_level': level},
      );
    }
    if (!mounted) return;
    context.read<AuthController>().markExpansionOnboardingComplete();
    _profileSaveSucceeded = true;
    context.go('/welcome-intro');
  }

  void _chooseCompleteProfile() {
    unawaited(ExpansionAnalytics.log('onboarding_full_profile_chosen', sourceScreen: 'onboarding'));
    _goTo(_fullStart);
  }

  void _chooseContinueMinimal() {
    unawaited(ExpansionAnalytics.log('onboarding_minimal_continue_chosen', sourceScreen: 'onboarding'));
    unawaited(_finish('minimal'));
  }

  /// Last page of the full profile: saves everything.
  Future<void> _saveFull() async {
    for (final page in const [0, 1, 2, 4, 5, 6, 7]) {
      if (!_validatePage(page)) {
        final message = _error;
        _attempted.add(page);
        _goTo(page);
        setState(() => _error = message);
        return;
      }
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    unawaited(ExpansionAnalytics.log('onboarding_save_submitted', sourceScreen: 'onboarding'));
    try {
      // Empty is expected (and fine) for an account with no Expansion role yet —
      // onboarding is universal now (open sign-up / Conference-only accounts go
      // through it too); `saveExpansionProfile` saves normally with an empty
      // `roles` list rather than granting any Expansion role.
      final roles = context.read<AuthController>().expansionOnboardingRoles;
      final includeGraduatedCityProgram = _needsAlumniCityProgram(context);
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) throw StateError('Not signed in');
      String? photoUrl;
      String? logoUrl;
      if (_pickedProfilePhoto != null) {
        photoUrl = await _uploadProfileImage(uid, _pickedProfilePhoto!);
      }
      if (_pickedBusinessLogo != null) {
        logoUrl = await _uploadProfileImage(uid, _pickedBusinessLogo!, subfolder: 'logo');
      }
      await UserProfileRepository().saveExpansionProfile(
        roles: roles,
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
        tribe: _selectedTribe!,
        workFlexibility: _flexibility,
        weeklyHours: _weeklyHours,
        workOwnership: _ownership,
        linkedin: _linkedin.text,
        portfolio: _portfolio.text,
        instagram: _instagram.text,
        facebook: _facebook.text,
        tiktok: _tiktok.text,
        photoUrl: photoUrl,
        businessLogoUrl: logoUrl,
        graduatedCityProgram:
            includeGraduatedCityProgram ? _graduatedCityProgram.text.trim() : null,
        emailOptIn: _emailOptIn,
        termsVersion: _termsVersion,
      );
      if (photoUrl != null && photoUrl.isNotEmpty) {
        await FirebaseAuth.instance.currentUser?.updatePhotoURL(photoUrl);
      }
      if (!mounted) return;
      await _finish('full');
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'onboarding_save_failed',
          sourceScreen: 'onboarding',
          extra: ExpansionAnalytics.errorExtras(e, code: 'save_expansion_profile'),
        ),
      );
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Why each page asks what it asks (beta feedback: say WHY we collect it).
  static const Map<int, String> _purposes = {
    0: 'Review and accept to start building your profile',
    1: 'So members know who they are meeting',
    2: 'Powers the matching algorithm: who can help you grow',
    4: 'Helps us serve you and fellow alumni better',
    5: 'Powers the matching algorithm: what you can offer others',
    6: 'Powers the matching algorithm: what others can teach you',
    7: 'Helps us place you in the right community',
    8: 'Powers the matching algorithm: matches that fit how you work',
    9: 'Helps matched members get to know you',
  };

  Future<String> _uploadProfileImage(String uid, XFile x, {String subfolder = 'avatar'}) async {
    final safeName = x.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final objectName = '${subfolder}_${DateTime.now().millisecondsSinceEpoch}_$safeName';
    final ref = FirebaseStorage.instance.ref().child('users/$uid/profile/$objectName');
    final bytes = await x.readAsBytes();
    if (bytes.length > _maxImageBytes) {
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

  Future<void> _pickProfilePhoto() async {
    try {
      final x = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        imageQuality: 88,
      );
      if (x == null) return;
      if (await x.length() > _maxImageBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Image must be 10MB or smaller.')),
          );
        }
        return;
      }
      setState(() => _pickedProfilePhoto = x);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _pickBusinessLogo() async {
    try {
      final x = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        imageQuality: 88,
      );
      if (x == null) return;
      if (await x.length() > _maxImageBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Image must be 10MB or smaller.')),
          );
        }
        return;
      }
      setState(() => _pickedBusinessLogo = x);
      unawaited(
        ExpansionAnalytics.log(
          'onboarding_business_logo_picked',
          sourceScreen: 'onboarding',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  void _toggleOfferedCategory(String title) {
    setState(() {
      _expandedOfferedCategoryTitle =
          _expandedOfferedCategoryTitle == title ? null : title;
    });
  }

  void _toggleSeekingCategory(String title) {
    setState(() {
      _expandedSeekingCategoryTitle =
          _expandedSeekingCategoryTitle == title ? null : title;
    });
  }

  void _toggleConfidentSkill(String skill) {
    final wasSelected = _confidentSkills.contains(skill);
    setState(() {
      if (wasSelected) {
        _confidentSkills.remove(skill);
      } else {
        _confidentSkills.add(skill);
      }
    });
    unawaited(
      ExpansionAnalytics.log(
        'onboarding_confident_skill_toggled',
        sourceScreen: 'onboarding',
        extra: <String, Object?>{'selected': !wasSelected},
      ),
    );
  }

  void _toggleDesiredSkill(String skill) {
    final wasSelected = _desiredSkills.contains(skill);
    setState(() {
      if (wasSelected) {
        _desiredSkills.remove(skill);
      } else {
        _desiredSkills.add(skill);
      }
    });
    unawaited(
      ExpansionAnalytics.log(
        'onboarding_desired_skill_toggled',
        sourceScreen: 'onboarding',
        extra: <String, Object?>{'selected': !wasSelected},
      ),
    );
  }

  void _toggleGoal(String goal) {
    final wasSelected = _selectedGoals.contains(goal);
    setState(() {
      if (wasSelected) {
        _selectedGoals.remove(goal);
      } else {
        _selectedGoals.add(goal);
      }
    });
    unawaited(
      ExpansionAnalytics.log(
        'onboarding_goal_toggled',
        sourceScreen: 'onboarding',
        extra: <String, Object?>{'selected': !wasSelected},
      ),
    );
  }

  static String _flexibilityLabel(int v) {
    if (v <= 2) return 'Strict 9-5';
    if (v <= 4) return 'Mostly structured';
    if (v <= 6) return 'Some flexibility';
    if (v <= 8) return 'Very flexible';
    return 'No set schedule';
  }

  static String _ownershipLabel(int v) {
    if (v <= 2) return 'Employee';
    if (v <= 4) return 'Contractor/Freelancer';
    if (v <= 6) return 'Co-founder/Partner';
    if (v <= 8) return 'Majority owner';
    return 'Full company owner';
  }

  @override
  Widget build(BuildContext context) {
    final email = FirebaseAuth.instance.currentUser?.email ?? '';

    // Redesign mockup › VIEWS.role / skills / setup step chrome: back bar
    // titled "Step n of N", the glowing progress line, then each page's
    // eyebrow, headline, body and fields, ending in block pills.
    return XrPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildStepBar(context),
                XrProgress(value: _progressValue()),
              ],
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pageController,
              physics: const NeverScrollableScrollPhysics(),
              onPageChanged: (i) => setState(() => _stepIndex = i),
              children: [
                _buildStepTerms(context),
                _buildStepBasics(context),
                _buildStepGoals(context),
                _buildCheckpoint(context),
                _buildStepAbout(context, email),
                _buildStepConfidentSkills(context),
                _buildStepDesiredSkills(context),
                _buildStepTribe(context),
                _buildStepWorkStructure(context),
                _buildStepProfileLinks(context),
              ],
            ),
          ),
        ],
      ),
    );
  }

  bool get _canGoBack => _stepIndex != 0 && _stepIndex != _checkpointIndex;

  /// "Step n of N" within the current phase (quick start or full profile).
  String _stepTitle() {
    if (_stepIndex == _checkpointIndex) return 'Quick start done';
    final quick = _stepIndex < _checkpointIndex;
    final count = quick ? _quickStepCount : _fullStepCount;
    final position = quick ? _stepIndex : _stepIndex - _fullStart;
    return 'Step ${position + 1} of $count';
  }

  double _progressValue() {
    if (_stepIndex == _checkpointIndex) return 1;
    final quick = _stepIndex < _checkpointIndex;
    final count = quick ? _quickStepCount : _fullStepCount;
    final position = quick ? _stepIndex : _stepIndex - _fullStart;
    return (position + 1) / count;
  }

  /// `.back` bar — the back button only where a previous step exists.
  Widget _buildStepBar(BuildContext context) {
    if (_canGoBack) {
      return XrBackBar(title: _stepTitle(), onBack: _saving ? () {} : _previousStep);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            const SizedBox(width: 40),
            Expanded(
              child: Text(_stepTitle(), textAlign: TextAlign.center, style: Xr.backTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const SizedBox(width: 40),
          ],
        ),
      ),
    );
  }

  /// A scrolling step page.
  Widget _page(List<Widget> children) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 40),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }

  /// Eyebrow (why we ask), headline, and the body line saying whether the
  /// step is required.
  Widget _stepHeader(BuildContext context, {required String title, required bool required, String? instruction}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          XrEyebrow(_purposes[_stepIndex] ?? ''),
          const SizedBox(height: 10),
          Text(title, style: Xr.headline),
          const SizedBox(height: 6),
          Text(
            instruction ??
                (required
                    ? 'You must complete this step to continue. Fields marked * are required.'
                    : 'You can skip this step — tap Continue to move on.'),
            style: Xr.bodyText,
          ),
        ],
      ),
    );
  }

  Widget _errorBanner() {
    if (_error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Text(_error!, style: Xr.bodyText.copyWith(color: Xr.accentText)),
    );
  }

  /// Solid Continue + ghost Back (where there is a previous step), then the
  /// sign-out link.
  Widget _navBar({String nextLabel = 'Continue', VoidCallback? onNext}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _errorBanner(),
        const SizedBox(height: 22),
        XrPill(label: nextLabel, block: true, busy: _saving, onPressed: _saving ? null : (onNext ?? _nextStep)),
        if (_canGoBack) ...[
          const SizedBox(height: 10),
          XrPill(label: 'Back', kind: XrPillKind.ghost, block: true, onPressed: _saving ? null : _previousStep),
        ],
        const SizedBox(height: 8),
        _signOutLink(),
      ],
    );
  }

  Widget _signOutLink() {
    return Center(
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: Xr.muted,
          minimumSize: const Size(44, 44),
          textStyle: const TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500),
        ),
        onPressed: _saving
            ? null
            : () async {
                await FirebaseAuth.instance.signOut();
                if (mounted) context.go('/');
              },
        child: const Text('Sign out'),
      ),
    );
  }

  /// An outline that turns alert-red around a required choice group left empty.
  Widget _choiceGroup({required bool missing, required Widget child}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: missing ? const EdgeInsets.all(8) : EdgeInsets.zero,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Xr.rChip + 4),
        border: Border.all(color: missing ? Xr.alert : Colors.transparent),
      ),
      child: child,
    );
  }

  /// `.grid2` of `.roletile`s.
  Widget _tileGrid(List<Widget> tiles) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 10));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[i]),
              const SizedBox(width: 10),
              Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox.shrink()),
            ],
          ),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows);
  }

  static const Map<String, String> _goalIcons = {
    'Learn more soft skills (networking, lead generation)': 'msg',
    'Learn more technical skills': 'cpu',
    'Sell skills/services': 'coin',
    'Buy skills/services': 'bag',
    'Grow my network': 'globe',
    'Build partnerships': 'hand',
  };

  static const _termsText = '''Last update: July 2023

These Terms of Use ("Site Terms") state the terms and conditions under which you may use our website and mobile application (the "Sites"). By accessing, browsing, and/or using the Sites you acknowledge that you have read, understood, and agree to be legally bound by the Site Terms and our Privacy Policy.

INTELLECTUAL PROPERTY
All information and content available on the Sites is the property of MORTAR, its affiliates, partners or licensors, and is protected by United States and international laws, including laws governing copyrights and trademarks.

LIMITED LICENSE
We grant you a limited, non-exclusive, non-sublicensable and revocable license to access and use the Sites for your own personal, non-commercial use. You may not reproduce, modify, distribute, or display the Sites or any Site Content except as permitted herein. You expressly agree to indemnify, defend and hold harmless MORTAR against any liability arising out of your use of the Sites or breach of the Site Terms.

CODE OF CONDUCT
By accessing or using the Sites you agree not to: use the Sites in breach of these Terms; harass, threaten, stalk or cause distress to any person; impersonate another person or entity; introduce viruses or harmful code; gain unauthorized access to any computer system; or engage in conduct constituting a criminal or civil offense.

USER CONTENT
You are entirely responsible for any content you submit to the Sites. You agree not to post content that is unlawful, defamatory, obscene, harassing, fraudulent, infringes intellectual property rights, contains private information of third parties, or contains viruses or other harmful files. MORTAR reserves the right to remove any content that violates these Terms.

RIGHTS TO USER CONTENT
By posting User Content, you grant MORTAR a nonexclusive, royalty-free, perpetual, irrevocable and fully sublicensable right to use, reproduce, modify, adapt, translate, distribute, publish, and create derivative works from such content throughout the world in any media.

DISCLAIMER & LIMITATION OF LIABILITY
The Sites and all materials are provided "as is" without warranties of any kind. IN NO EVENT SHALL MORTAR BE LIABLE FOR ANY DIRECT, INDIRECT, SPECIAL, PUNITIVE, INCIDENTAL, OR CONSEQUENTIAL DAMAGES ARISING OUT OF OR IN CONNECTION WITH YOUR USE OF THE SITES.

DISPUTES
These Site Terms are governed by the laws of the United States and the State of Ohio. All disputes shall be resolved in a court of competent jurisdiction located in Hamilton County, Ohio.

CONTACT US
MORTAR, 340 Reading Road, Cincinnati, Ohio 45202
www.wearemortar.com''';

  Widget _buildStepTerms(BuildContext context) {
    final termsMissing = _showFieldErrors() && !_termsAccepted;
    return _page([
      _stepHeader(
        context,
        title: 'Welcome to MORTAR',
        required: true,
        instruction: 'Please review and agree to our Terms of Use before continuing.',
      ),
      // Scrollable terms box
      Container(
        height: 220,
        decoration: BoxDecoration(
          gradient: Xr.chip,
          border: Border.all(color: Xr.chipBorder),
          borderRadius: BorderRadius.circular(Xr.rChip),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(Xr.rChip),
          child: const SingleChildScrollView(
            padding: EdgeInsets.all(14),
            child: Text(
              _termsText,
              style: TextStyle(fontFamily: Xr.font, fontSize: 11, height: 1.5, fontWeight: FontWeight.w300, color: Xr.body),
            ),
          ),
        ),
      ),
      const SizedBox(height: 20),
      _tileGrid([
        // Terms acceptance -- required
        _RoleTile(
          icon: 'doc',
          selected: _termsAccepted,
          missing: termsMissing,
          semanticsLabel: 'I have read and agree to the MORTAR Terms of Use (required)',
          onTap: () => setState(() => _termsAccepted = !_termsAccepted),
          label: const Text.rich(
            TextSpan(
              children: [
                TextSpan(text: 'I agree to the MORTAR Terms of Use'),
                TextSpan(text: ' *', style: TextStyle(color: Xr.accentText, fontWeight: FontWeight.w700)),
              ],
            ),
            textAlign: TextAlign.center,
          ),
        ),
        // Email opt-in -- optional
        _RoleTile(
          icon: 'msg',
          selected: _emailOptIn,
          semanticsLabel: 'Email me MORTAR updates (optional)',
          onTap: () => setState(() => _emailOptIn = !_emailOptIn),
          label: const Text('Email me MORTAR updates (optional)', textAlign: TextAlign.center),
        ),
      ]),
      const SizedBox(height: 12),
      const Text(
        'Emails cover course updates, events, and community news. You can change this in your settings.',
        style: Xr.caption,
      ),
      _navBar(),
    ]);
  }

  Widget _buildStepBasics(BuildContext context) {
    return _page([
      _stepHeader(context, title: 'About you', required: true),
      if (!_nameFromSignUp) _labeledField('First name', _firstName, required: true),
      _labeledField('Profession', _profession, required: true),
      _navBar(),
    ]);
  }

  Widget _buildStepGoals(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'How can we help your business grow?',
        required: true,
        instruction: 'You must complete this step to continue. Select all that apply.',
      ),
      _choiceGroup(
        missing: _showFieldErrors() && _selectedGoals.isEmpty,
        child: _tileGrid([
          for (final goal in kBusinessGoals)
            _RoleTile(
              icon: _goalIcons[goal] ?? 'spark',
              selected: _selectedGoals.contains(goal),
              semanticsLabel: goal,
              onTap: () => _toggleGoal(goal),
              label: Text(goal, textAlign: TextAlign.center),
            ),
        ]),
      ),
      _navBar(),
    ]);
  }

  /// Between the phases (`VIEWS.setup`): the minimal profile is saved; a ring
  /// shows real progress, "Up next" lists the full-profile sections and
  /// "Done" what quick start covered. Enter now or keep going.
  Widget _buildCheckpoint(BuildContext context) {
    final name = _firstName.text.trim();
    final profession = _profession.text.trim();
    final done = <(String, String)>[
      ('Accept the Terms of Use', _emailOptIn ? 'Accepted · MORTAR emails on' : 'Accepted'),
      ('About you', [name, profession].where((s) => s.isNotEmpty).join(' · ')),
      ('Business goals', '${_selectedGoals.length} selected'),
    ];
    const upNext = <(String, String)>[
      ('Identity + location', 'City, cohort, photo, bio and company'),
      ('Skills you can offer', 'Pick at least $_minSkills'),
      ('Skills you want to learn', 'Pick at least $_minSkills'),
      ('Your tribe', 'The industry community you belong to'),
      ('Work structure', 'Flexibility, hours and ownership (optional)'),
      ('Profile links', 'LinkedIn, portfolio and socials (optional)'),
    ];
    final total = done.length + upNext.length;
    return _page([
      XrPanel(
        glow: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                XrRing(
                  fraction: done.length / total,
                  label: '${done.length}/$total',
                  size: 74,
                  inner: 60,
                  centre: const Color(0xFF120608),
                ),
                const SizedBox(width: 18),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      XrEyebrow('Almost there'),
                      SizedBox(height: 6),
                      Text('Finish your\nmember profile', style: Xr.h2),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'Your basic profile is saved, so you can go in now. Complete your profile to get the full Mortarverse experience.',
              style: Xr.bodyText,
            ),
          ],
        ),
      ),
      const XrSection('Up next'),
      for (var i = 0; i < upNext.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        XrChip(
          onTap: _saving ? null : _chooseCompleteProfile,
          child: _checklistRow(upNext[i].$1, upNext[i].$2, on: false, chevron: true),
        ),
      ],
      const XrSection('Done'),
      for (var i = 0; i < done.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        XrChip(opacity: .75, child: _checklistRow(done[i].$1, done[i].$2, on: true)),
      ],
      _errorBanner(),
      const SizedBox(height: 24),
      XrPill(label: 'Complete profile', block: true, onPressed: _saving ? null : _chooseCompleteProfile),
      const SizedBox(height: 10),
      XrPill(label: 'Continue', kind: XrPillKind.ghost, block: true, onPressed: _saving ? null : _chooseContinueMinimal),
      const SizedBox(height: 8),
      _signOutLink(),
    ]);
  }

  Widget _checklistRow(String title, String subtitle, {required bool on, bool chevron = false}) {
    return Row(
      children: [
        XrCheck(on: on),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Xr.strongSmall),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(subtitle, style: Xr.captionPlain),
              ],
            ],
          ),
        ),
        if (chevron) const XrIcon('chev', size: 18, color: Xr.muted),
      ],
    );
  }

  Widget _buildStepAbout(BuildContext context, String email) {
    return _page([
      _stepHeader(context, title: 'Identity + location', required: true),
      if (!_nameFromSignUp) _labeledField('Last name', _lastName, required: true),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _labeledField('City', _city, required: true)),
          const SizedBox(width: 12),
          Expanded(child: _labeledField('State (or metro)', _state, required: true)),
        ],
      ),
      _fieldLabel('Cohort', required: true),
      XrTags(
        children: [
          _ChoiceTag(
            label: 'I am in a cohort',
            selected: !_notInCohort,
            radio: true,
            onTap: () => setState(() => _notInCohort = false),
          ),
          _ChoiceTag(
            label: 'Not in a cohort',
            selected: _notInCohort,
            radio: true,
            onTap: () => setState(() {
              _notInCohort = true;
            }),
          ),
        ],
      ),
      if (!_notInCohort) ...[
        if (_cohortProvisioned && !_cohortIdIsBlank()) ...[
          _fieldLabel('Cohort ID', required: true),
          _ReadOnlyBox(value: _cohortId.text.trim()),
        ] else ...[
          _labeledField('Cohort ID', _cohortId, required: true),
        ],
      ],
      if (_needsAlumniCityProgram(context)) ...[
        _labeledField('What city program did you graduate from?', _graduatedCityProgram, required: true),
      ],
      _fieldLabel('Profile photo', required: false),
      _imagePickRow(
        icon: 'cam',
        label: _pickedProfilePhoto == null ? 'Add profile photo' : _pickedProfilePhoto!.name,
        onPick: _saving ? null : _pickProfilePhoto,
        picked: _pickedProfilePhoto != null,
        onClear: () => setState(() => _pickedProfilePhoto = null),
      ),
      _fieldLabel('Business logo', required: false),
      _imagePickRow(
        icon: 'image',
        label: _pickedBusinessLogo == null ? 'Add business logo' : _pickedBusinessLogo!.name,
        onPick: _saving ? null : _pickBusinessLogo,
        picked: _pickedBusinessLogo != null,
        onClear: () => setState(() => _pickedBusinessLogo = null),
      ),
      _labeledField('Bio', _bio, maxLines: 4, required: true),
      _labeledField('Business or Company name', _company, required: true),
      _fieldLabel('Email', required: false, showOptional: false),
      _ReadOnlyBox(value: email.isEmpty ? '--' : email),
      _navBar(),
    ]);
  }

  /// A chip-surface row to pick an image, with a clear button once set.
  /// Disabled (pick and clear) while saving, as before.
  Widget _imagePickRow({
    required String icon,
    required String label,
    required VoidCallback? onPick,
    required bool picked,
    required VoidCallback onClear,
  }) {
    return Opacity(
      opacity: onPick == null ? .5 : 1,
      child: XrChip(
        onTap: onPick,
        padding: EdgeInsets.fromLTRB(14, picked ? 6 : 13, picked ? 6 : 14, picked ? 6 : 13),
        child: Row(
          children: [
            XrIcon(icon, color: Xr.accentText),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Xr.strongSmall),
            ),
            if (picked)
              XrIconButton(icon: 'x', size: 34, tooltip: 'Remove', onTap: _saving ? null : onClear)
            else
              const XrIcon('plus', size: 18, color: Xr.muted),
          ],
        ),
      ),
    );
  }

  Widget _buildStepConfidentSkills(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'What skills are you confident in?',
        required: true,
        instruction: 'You must select at least $_minSkills skills to continue. Open a category to pick specific skills.',
      ),
      _choiceGroup(
        missing: _showFieldErrors() && _confidentSkills.length < _minSkills,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < kCurriculumSkillCategories.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              CurriculumSkillCategoryCard(
                category: kCurriculumSkillCategories[i],
                expanded: _expandedOfferedCategoryTitle == kCurriculumSkillCategories[i].title,
                selectedSkills: _confidentSkills,
                onHeaderTap: () => _toggleOfferedCategory(kCurriculumSkillCategories[i].title),
                onSkillToggle: _toggleConfidentSkill,
              ),
            ],
          ],
        ),
      ),
      _navBar(nextLabel: 'Continue · ${_confidentSkills.length} skills'),
    ]);
  }

  Widget _buildStepDesiredSkills(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'What skills do you want to acquire?',
        required: true,
        instruction: 'You must select at least $_minSkills skills to continue. Open a category to pick specific skills.',
      ),
      _choiceGroup(
        missing: _showFieldErrors() && _desiredSkills.length < _minSkills,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < kCurriculumSkillCategories.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              CurriculumSkillCategoryCard(
                category: kCurriculumSkillCategories[i],
                expanded: _expandedSeekingCategoryTitle == kCurriculumSkillCategories[i].title,
                selectedSkills: _desiredSkills,
                onHeaderTap: () => _toggleSeekingCategory(kCurriculumSkillCategories[i].title),
                onSkillToggle: _toggleDesiredSkill,
              ),
            ],
          ],
        ),
      ),
      _navBar(nextLabel: 'Continue · ${_desiredSkills.length} skills'),
    ]);
  }

  Widget _buildStepTribe(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'What tribe are you in?',
        required: true,
        instruction: 'You must select one to continue.',
      ),
      _choiceGroup(
        missing: _showFieldErrors() && _selectedTribe == null,
        child: XrTags(
          children: [
            for (final ind in kIndustries)
              _ChoiceTag(
                label: ind,
                selected: _selectedTribe == ind,
                radio: true,
                onTap: () => setState(() => _selectedTribe = ind),
              ),
          ],
        ),
      ),
      _navBar(),
    ]);
  }

  /// One work-structure slider: name + current value, the slider, range ends.
  Widget _sliderBlock({
    required String title,
    required String valueLabel,
    required Slider slider,
    required String minLabel,
    required String maxLabel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(title, style: Xr.strongSmall)),
            Text(valueLabel, style: Xr.captionPlain.copyWith(fontSize: 12, color: Xr.accentText)),
          ],
        ),
        slider,
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(minLabel, style: Xr.captionPlain),
            Text(maxLabel, style: Xr.captionPlain),
          ],
        ),
      ],
    );
  }

  Widget _buildStepWorkStructure(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'What is your ideal work structure?',
        required: false,
        instruction: 'Adjust the sliders to match your preferences, or tap Continue to keep the defaults.',
      ),
      SliderTheme(
        data: SliderTheme.of(context).copyWith(
          activeTrackColor: Xr.accent,
          inactiveTrackColor: const Color(0x24FFFFFF),
          thumbColor: Xr.accent,
          overlayColor: Xr.accent.withValues(alpha: 0.16),
          activeTickMarkColor: Colors.transparent,
          inactiveTickMarkColor: Colors.transparent,
          valueIndicatorColor: Xr.accent,
          valueIndicatorTextStyle: const TextStyle(
            fontFamily: Xr.font,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
          trackHeight: 4,
        ),
        child: XrPanel(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sliderBlock(
                title: 'Flexibility',
                valueLabel: _flexibilityLabel(_flexibility),
                slider: Slider(
                  value: _flexibility.toDouble(),
                  min: 1,
                  max: 10,
                  divisions: 9,
                  label: '$_flexibility',
                  onChanged: (v) => setState(() => _flexibility = v.round()),
                  onChangeEnd: (v) {
                    unawaited(
                      ExpansionAnalytics.log(
                        'onboarding_work_structure_changed',
                        sourceScreen: 'onboarding',
                        extra: <String, Object?>{'axis': 'flexibility', 'value': v.round()},
                      ),
                    );
                  },
                ),
                minLabel: '1 -- Strict 9-5',
                maxLabel: '10 -- No set schedule',
              ),
              const XrHair(),
              _sliderBlock(
                title: 'Weekly hours',
                valueLabel: '$_weeklyHours hours/week',
                slider: Slider(
                  value: _weeklyHours.toDouble(),
                  min: 20,
                  max: 80,
                  divisions: 12,
                  label: '$_weeklyHours',
                  onChanged: (v) => setState(() => _weeklyHours = (v / 5).round() * 5),
                  onChangeEnd: (v) {
                    unawaited(
                      ExpansionAnalytics.log(
                        'onboarding_work_structure_changed',
                        sourceScreen: 'onboarding',
                        extra: <String, Object?>{'axis': 'weekly_hours', 'value': (v / 5).round() * 5},
                      ),
                    );
                  },
                ),
                minLabel: '20 hours',
                maxLabel: '80 hours',
              ),
              const XrHair(),
              _sliderBlock(
                title: 'Ownership',
                valueLabel: _ownershipLabel(_ownership),
                slider: Slider(
                  value: _ownership.toDouble(),
                  min: 1,
                  max: 10,
                  divisions: 9,
                  label: '$_ownership',
                  onChanged: (v) => setState(() => _ownership = v.round()),
                  onChangeEnd: (v) {
                    unawaited(
                      ExpansionAnalytics.log(
                        'onboarding_work_structure_changed',
                        sourceScreen: 'onboarding',
                        extra: <String, Object?>{'axis': 'ownership', 'value': v.round()},
                      ),
                    );
                  },
                ),
                minLabel: '1 -- Employee',
                maxLabel: '10 -- Company owner',
              ),
            ],
          ),
        ),
      ),
      _navBar(),
    ]);
  }

  Widget _buildStepProfileLinks(BuildContext context) {
    return _page([
      _stepHeader(
        context,
        title: 'Profile links & visibility',
        required: false,
        instruction: 'Add your social media and portfolio links, or leave them blank.',
      ),
      _labeledField('LinkedIn URL', _linkedin, keyboardType: TextInputType.url),
      _labeledField('Portfolio URL', _portfolio, keyboardType: TextInputType.url),
      _labeledField('Instagram', _instagram),
      _labeledField('Facebook', _facebook),
      _labeledField('TikTok', _tiktok),
      _navBar(nextLabel: 'Complete profile', onNext: _saveFull),
    ]);
  }

  /// `.lbl` with an accent `*` when required, "(optional)" otherwise.
  Widget _fieldLabel(String label, {required bool required, bool showOptional = true}) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 7),
      child: Text.rich(
        TextSpan(
          text: label.toUpperCase(),
          style: Xr.label,
          children: [
            if (required)
              const TextSpan(text: ' *', style: TextStyle(color: Xr.accentText, fontWeight: FontWeight.w700))
            else if (showOptional)
              const TextSpan(
                text: '  (optional)',
                style: TextStyle(fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, letterSpacing: 0, color: Xr.faint),
              ),
          ],
        ),
      ),
    );
  }

  /// `.lbl` + `.inp` / `.ta`, with an accent `*` on required labels and a
  /// "Required" error once Continue was tried.
  Widget _labeledField(
    String label,
    TextEditingController c, {
    int maxLines = 1,
    bool required = false,
    TextInputType? keyboardType,
  }) {
    final missing = required && _showFieldErrors() && c.text.trim().isEmpty;
    final multiline = maxLines > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _fieldLabel(label, required: required, showOptional: false),
        TextField(
          controller: c,
          minLines: multiline ? maxLines : 1,
          maxLines: maxLines,
          keyboardType: multiline ? TextInputType.multiline : (keyboardType ?? TextInputType.text),
          textCapitalization: keyboardType == TextInputType.url ? TextCapitalization.none : TextCapitalization.sentences,
          // Rebuild so a field's "Required" clears as soon as it is filled.
          onChanged: missing ? (_) => setState(() {}) : null,
          cursorColor: Xr.accent,
          style: multiline
              ? const TextStyle(fontFamily: Xr.font, fontSize: 14, fontWeight: FontWeight.w300, color: Colors.white)
              : Xr.input,
          decoration: XrInput.decoration(multiline: multiline).copyWith(errorText: missing ? 'Required' : null),
        ),
      ],
    );
  }
}

/// `.roletile` — 16 radius, 128 min tall, icon over a centred 12.5/500 label;
/// `.on` is the accent border with a red wash and glow. Announced as a
/// checkbox named by its label.
class _RoleTile extends StatelessWidget {
  const _RoleTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.semanticsLabel,
    this.missing = false,
  });

  final String icon;
  final Widget label;
  final bool selected;
  final VoidCallback onTap;
  final String semanticsLabel;

  /// Required and left unticked after Continue — alert border.
  final bool missing;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rChip);
    final border = selected ? Xr.accent : missing ? Xr.alert : const Color(0x1FFFFFFF);
    return Semantics(
      container: true,
      enabled: true,
      checked: selected,
      label: semanticsLabel,
      onTap: onTap,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        constraints: const BoxConstraints(minHeight: 128),
        decoration: BoxDecoration(
          color: selected ? null : const Color(0x0DFFFFFF),
          gradient: selected ? Xr.linear(160, const [Color(0x4DE41A28), Color(0x0DE41A28)]) : null,
          borderRadius: r,
          border: Border.all(color: border),
          boxShadow: selected
              ? const [BoxShadow(color: Color(0xE6E41A28), blurRadius: 30, offset: Offset(0, 10), spreadRadius: -14)]
              : const [],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  XrIcon(icon, size: 30, stroke: 1.5, color: Xr.accentText),
                  const SizedBox(height: 12),
                  DefaultTextStyle(
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontFamily: Xr.font, fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w500, color: Colors.white),
                    child: label,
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

/// `.tag` choice (the mockup's skill-tag look, with a tick when on);
/// announced as a checkbox, or a radio for single-choice groups.
class _ChoiceTag extends StatelessWidget {
  const _ChoiceTag({
    required this.label,
    required this.selected,
    required this.onTap,
    this.radio = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Single-choice group (announced as a radio rather than a checkbox).
  final bool radio;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      enabled: true,
      checked: selected,
      inMutuallyExclusiveGroup: radio,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: XrTag(
        label,
        on: selected,
        onTap: onTap,
        leading: selected ? const XrIcon('check', size: 12, stroke: 2.6, color: Colors.white) : null,
      ),
    );
  }
}

/// A read-only value in the `.inp` shape (signed-in email, provisioned
/// cohort ID); not editable here.
class _ReadOnlyBox extends StatelessWidget {
  const _ReadOnlyBox({required this.value});

  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: const Color(0x0DFFFFFF),
        borderRadius: BorderRadius.circular(Xr.rCtl),
        border: Border.all(color: const Color(0x2EFFFFFF)),
      ),
      child: Text(
        value,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Xr.input.copyWith(color: Xr.muted),
      ),
    );
  }
}
