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
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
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

    // Claude Design "Current app style" › AppOnboarding.dc.html: black frame,
    // red planet top-right, 44px back chevron, gold italic step eyebrow,
    // 28/600 title, tracked section heads, 40px choice pills, 52px red pill.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBar(context),
                _buildProgress(context),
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
          ),
        ],
      ),
    );
  }

  /// Back chevron (on every page that had a Back button) and Sign out.
  Widget _buildTopBar(BuildContext context) {
    final canGoBack = _stepIndex != 0 && _stepIndex != _checkpointIndex;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            if (canGoBack)
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: 'Back',
                  onPressed: _saving ? null : _previousStep,
                  icon: const Icon(Icons.chevron_left_rounded, size: 26, color: Colors.white),
                ),
              ),
            const Spacer(),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Ex.muted,
                minimumSize: const Size(44, 44),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                textStyle: const TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 12, fontWeight: FontWeight.w500),
              ),
              onPressed: _saving
                  ? null
                  : () async {
                      await FirebaseAuth.instance.signOut();
                      if (context.mounted) context.go('/');
                    },
              child: const Text('Sign out'),
            ),
          ],
        ),
      ),
    );
  }

  /// Phase + step eyebrow, numbered dots for the current phase, and why the
  /// step exists.
  Widget _buildProgress(BuildContext context) {
    if (_stepIndex == _checkpointIndex) return const SizedBox(height: 8);
    final quick = _stepIndex < _checkpointIndex;
    final count = quick ? _quickStepCount : _fullStepCount;
    final position = quick ? _stepIndex : _stepIndex - _fullStart;
    final phase = quick ? 'Quick start' : 'Full profile';
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExEyebrow('$phase · Step ${position + 1} of $count'),
          const SizedBox(height: 10),
          Row(
            children: [
              for (var i = 0; i < count; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                _StepDot(
                  label: '${i + 1}',
                  state: i < position
                      ? _DotState.done
                      : i == position
                      ? _DotState.active
                      : _DotState.upcoming,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Text(_purposes[_stepIndex] ?? '', style: Ex.lede),
        ],
      ),
    );
  }

  /// Title block for every step, led by an unmissable REQUIRED / OPTIONAL badge.
  Widget _stepHeader(BuildContext context, {required String title, required bool required, String? instruction}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _RequirementBadge(required: required),
        const SizedBox(height: 10),
        Text(title, style: Ex.screenTitle),
        const SizedBox(height: 10),
        Text(
          instruction ??
              (required
                  ? 'You must complete this step to continue. Fields marked * are required.'
                  : 'You can skip this step — tap Continue to move on.'),
          style: Ex.lede,
        ),
      ],
    );
  }

  /// "n of 3 minimum" — red until the requirement is met, then teal.
  Widget _countIndicator(int selected, int minimum, String noun) {
    final met = selected >= minimum;
    final color = met ? Ex.tealLight : Ex.live;
    return Row(
      children: [
        Icon(met ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            minimum == 1
                ? '$selected selected · at least 1 $noun required'
                : '$selected of $minimum minimum $noun selected',
            style: Ex.meta.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }

  Widget _errorBanner() {
    if (_error == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Ex.live.withValues(alpha: 0.12),
        borderRadius: const BorderRadius.all(Radius.circular(14)),
        border: Border.all(color: Ex.live),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, color: Ex.live, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_error!, style: Ex.meta.copyWith(color: Ex.live)),
          ),
        ],
      ),
    );
  }

  /// Primary action pinned under a step (Back lives in the top bar).
  Widget _navBar({String nextLabel = 'Continue', VoidCallback? onNext}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: ExPill(label: nextLabel, uppercase: false, busy: _saving, onPressed: _saving ? null : (onNext ?? _nextStep)),
    );
  }

  /// An outline that turns red around a required choice group left empty.
  Widget _choiceGroup({required bool missing, required Widget child}) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      padding: missing ? const EdgeInsets.all(10) : EdgeInsets.zero,
      decoration: BoxDecoration(
        borderRadius: Ex.cardRadius,
        border: Border.all(color: missing ? Ex.live : Colors.transparent),
      ),
      child: child,
    );
  }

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
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _stepHeader(
            context,
            title: 'Welcome to MORTAR',
            required: true,
            instruction: 'Please review and agree to our Terms of Use before continuing.',
          ),
          const SizedBox(height: 20),
          // Scrollable terms box
          Container(
            height: 220,
            decoration: BoxDecoration(
              gradient: Cosmic.panelFill,
              border: Border.all(color: Ex.hairline),
              borderRadius: Ex.cardRadius,
            ),
            child: const ClipRRect(
              borderRadius: Ex.cardRadius,
              child: SingleChildScrollView(
                padding: EdgeInsets.all(14),
                child: Text(
                  _termsText,
                  style: TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 11, height: 1.5, color: Ex.muted),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          // Terms acceptance -- required
          Container(
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              border: Border.all(color: _showFieldErrors() && !_termsAccepted ? Ex.live : Colors.transparent),
            ),
            child: InkWell(
              onTap: () => setState(() => _termsAccepted = !_termsAccepted),
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _BoardCheckbox(value: _termsAccepted, onChanged: (v) => setState(() => _termsAccepted = v ?? false)),
                  const SizedBox(width: 4),
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(top: 13),
                      child: Text.rich(
                        TextSpan(
                          style: _bodyText,
                          children: [
                            TextSpan(text: 'I have read and agree to the '),
                            TextSpan(
                              text: 'MORTAR Terms of Use',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            TextSpan(
                              text: ' *',
                              style: TextStyle(color: Ex.live, fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          // Email opt-in -- optional
          InkWell(
            onTap: () => setState(() => _emailOptIn = !_emailOptIn),
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _BoardCheckbox(value: _emailOptIn, onChanged: (v) => setState(() => _emailOptIn = v ?? false)),
                const SizedBox(width: 4),
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: 13),
                    child: Text(
                      'I agree to receive emails from MORTAR about course updates, events, and community news. (Optional -- you can change this in your settings)',
                      style: Ex.lede,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _errorBanner(),
          const SizedBox(height: 30),
          ExPill(label: 'Continue', uppercase: false, onPressed: _nextStep),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildStepBasics(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(context, title: 'About you', required: true),
                const SizedBox(height: 26),
                if (!_nameFromSignUp) _labeledField('First name', _firstName, required: true),
                _labeledField('Profession', _profession, required: true),
                _errorBanner(),
              ],
            ),
          ),
        ),
        _navBar(),
      ],
    );
  }

  Widget _buildStepGoals(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(
                  context,
                  title: 'How can we help your business grow?',
                  required: true,
                  instruction: 'You must complete this step to continue. Select all that apply.',
                ),
                const SizedBox(height: 26),
                _sectionHeading("I'm looking for"),
                const SizedBox(height: 10),
                _choiceGroup(
                  missing: _showFieldErrors() && _selectedGoals.isEmpty,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final goal in kBusinessGoals)
                        _ChoicePill(
                          label: goal,
                          selected: _selectedGoals.contains(goal),
                          activeColor: Ex.pink,
                          onTap: () => _toggleGoal(goal),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _countIndicator(_selectedGoals.length, 1, 'goal'),
                _errorBanner(),
              ],
            ),
          ),
        ),
        _navBar(),
      ],
    );
  }

  /// Between the phases: the minimal profile is saved; enter now or keep going.
  Widget _buildCheckpoint(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.check_circle_rounded, size: 64, color: Ex.teal),
          const SizedBox(height: 20),
          const Text(
            'Profile is minimally complete, fully complete profile to get the full '
            'Mortarverse experience.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 20,
              height: 1.35,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: Colors.white,
            ),
          ),
          _errorBanner(),
          const SizedBox(height: 30),
          ExPill(label: 'Complete profile', uppercase: false, onPressed: _saving ? null : _chooseCompleteProfile),
          const SizedBox(height: 10),
          ExPill(label: 'Continue', uppercase: false, kind: ExPillKind.outline, onPressed: _saving ? null : _chooseContinueMinimal),
        ],
      ),
    );
  }

  Widget _buildStepAbout(BuildContext context, String email) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(context, title: 'Identity + location', required: true),
                const SizedBox(height: 26),
                if (!_nameFromSignUp) _labeledField('Last name', _lastName, required: true),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _labeledField('City', _city, required: true)),
                    const SizedBox(width: 12),
                    Expanded(child: _labeledField('State (or metro)', _state, required: true)),
                  ],
                ),
                const SizedBox(height: 6),
                _fieldLabel(context, 'Cohort', required: true),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _ChoicePill(
                      label: 'I am in a cohort',
                      selected: !_notInCohort,
                      activeColor: Ex.gold,
                      radio: true,
                      onTap: () => setState(() => _notInCohort = false),
                    ),
                    _ChoicePill(
                      label: 'Not in a cohort',
                      selected: _notInCohort,
                      activeColor: Ex.gold,
                      radio: true,
                      onTap: () => setState(() {
                        _notInCohort = true;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                if (!_notInCohort) ...[
                  if (_cohortProvisioned && !_cohortIdIsBlank())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Text('Cohort ID: ${_cohortId.text.trim()}', style: Ex.lede.copyWith(fontSize: 14)),
                    )
                  else ...[
                    _labeledField('Cohort ID', _cohortId, required: true),
                  ],
                ],
                if (_needsAlumniCityProgram(context)) ...[
                  _labeledField('What city program did you graduate from?', _graduatedCityProgram, required: true),
                ],
                _fieldLabel(context, 'Profile photo', required: false),
                const SizedBox(height: 10),
                _imagePickRow(
                  icon: Icons.person_outline,
                  label: _pickedProfilePhoto == null ? 'Add profile photo' : _pickedProfilePhoto!.name,
                  onPick: _saving ? null : _pickProfilePhoto,
                  picked: _pickedProfilePhoto != null,
                  onClear: () => setState(() => _pickedProfilePhoto = null),
                ),
                const SizedBox(height: 18),
                _fieldLabel(context, 'Business logo', required: false),
                const SizedBox(height: 10),
                _imagePickRow(
                  icon: Icons.add_photo_alternate_outlined,
                  label: _pickedBusinessLogo == null ? 'Add business logo' : _pickedBusinessLogo!.name,
                  onPick: _saving ? null : _pickBusinessLogo,
                  picked: _pickedBusinessLogo != null,
                  onClear: () => setState(() => _pickedBusinessLogo = null),
                ),
                const SizedBox(height: 24),
                _labeledField('Bio', _bio, maxLines: 4, required: true),
                _labeledField('Business or Company name', _company, required: true),
                _ReadOnlyUnderline(label: 'Email', value: email.isEmpty ? '--' : email),
                _errorBanner(),
              ],
            ),
          ),
        ),
        _navBar(),
      ],
    );
  }

  /// Icon + 40px outline pill to pick an image, with a clear button once set.
  /// Disabled (pick and clear) while saving, as before.
  Widget _imagePickRow({
    required IconData icon,
    required String label,
    required VoidCallback? onPick,
    required bool picked,
    required VoidCallback onClear,
  }) {
    return Row(
      children: [
        Icon(icon, size: 40, color: Ex.muted),
        const SizedBox(width: 12),
        Expanded(
          child: ExPill(label: label, kind: ExPillKind.outline, height: 40, uppercase: false, onPressed: onPick),
        ),
        if (picked)
          IconButton(
            onPressed: _saving ? null : onClear,
            icon: const Icon(Icons.clear),
            color: Colors.white,
            disabledColor: Ex.faint,
          ),
      ],
    );
  }

  Widget _buildStepConfidentSkills(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _stepHeader(
                context,
                title: 'What skills are you confident in?',
                required: true,
                instruction:
                    'You must select at least $_minSkills skills to continue. Expand a category to choose specific skills.',
              ),
              const SizedBox(height: 26),
              _sectionHeading('I can offer'),
              const SizedBox(height: 10),
              _countIndicator(_confidentSkills.length, _minSkills, 'skills'),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            children: [
              for (final cat in kCurriculumSkillCategories)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: CurriculumSkillCategoryCard(
                    category: cat,
                    expanded: _expandedOfferedCategoryTitle == cat.title,
                    selectedSkills: _confidentSkills,
                    onHeaderTap: () => _toggleOfferedCategory(cat.title),
                    onSkillToggle: _toggleConfidentSkill,
                  ),
                ),
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _errorBanner()),
        _navBar(),
      ],
    );
  }

  Widget _buildStepDesiredSkills(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _stepHeader(
                context,
                title: 'What skills do you want to acquire?',
                required: true,
                instruction:
                    'You must select at least $_minSkills skills to continue. Expand a category to choose specific skills.',
              ),
              const SizedBox(height: 26),
              _sectionHeading("I'm looking for"),
              const SizedBox(height: 10),
              _countIndicator(_desiredSkills.length, _minSkills, 'skills'),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            children: [
              for (final cat in kCurriculumSkillCategories)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: CurriculumSkillCategoryCard(
                    category: cat,
                    expanded: _expandedSeekingCategoryTitle == cat.title,
                    selectedSkills: _desiredSkills,
                    onHeaderTap: () => _toggleSeekingCategory(cat.title),
                    onSkillToggle: _toggleDesiredSkill,
                  ),
                ),
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _errorBanner()),
        _navBar(),
      ],
    );
  }

  Widget _buildStepTribe(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(
                  context,
                  title: 'What tribe are you in?',
                  required: true,
                  instruction: 'You must select one to continue.',
                ),
                const SizedBox(height: 26),
                _choiceGroup(
                  missing: _showFieldErrors() && _selectedTribe == null,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final ind in kIndustries)
                        _ChoicePill(
                          label: ind,
                          selected: _selectedTribe == ind,
                          activeColor: Ex.gold,
                          radio: true,
                          onTap: () => setState(() => _selectedTribe = ind),
                        ),
                    ],
                  ),
                ),
                _errorBanner(),
              ],
            ),
          ),
        ),
        _navBar(),
      ],
    );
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
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(title, style: Ex.cardTitle),
            Text(valueLabel, style: Ex.meta.copyWith(fontSize: 13)),
          ],
        ),
        slider,
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(minLabel, style: Ex.meta.copyWith(fontSize: 11)),
            Text(maxLabel, style: Ex.meta.copyWith(fontSize: 11)),
          ],
        ),
      ],
    );
  }

  Widget _buildStepWorkStructure(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(
                  context,
                  title: 'What is your ideal work structure?',
                  required: false,
                  instruction: 'Adjust the sliders to match your preferences, or tap Continue to keep the defaults.',
                ),
                const SizedBox(height: 26),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: Ex.red,
                    inactiveTrackColor: Ex.hairline,
                    thumbColor: Colors.white,
                    overlayColor: Ex.red.withValues(alpha: 0.16),
                    activeTickMarkColor: Colors.transparent,
                    inactiveTickMarkColor: Colors.transparent,
                    valueIndicatorColor: Ex.red,
                    valueIndicatorTextStyle: const TextStyle(
                      fontFamily: Cosmic.fontFamily,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                    trackHeight: 3,
                  ),
                  child: ExGlassCard(
                    padding: const EdgeInsets.all(16),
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
                        const SizedBox(height: 24),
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
                        const SizedBox(height: 24),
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
              ],
            ),
          ),
        ),
        _navBar(),
      ],
    );
  }

  Widget _buildStepProfileLinks(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _stepHeader(
                  context,
                  title: 'Profile links & visibility',
                  required: false,
                  instruction: 'Add your social media and portfolio links, or leave them blank.',
                ),
                const SizedBox(height: 26),
                ExGlassCard(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _labeledField('LinkedIn URL', _linkedin),
                      _labeledField('Portfolio URL', _portfolio),
                      _labeledField('Instagram', _instagram),
                      _labeledField('Facebook', _facebook),
                      _labeledField('TikTok', _tiktok),
                    ],
                  ),
                ),
                _errorBanner(),
              ],
            ),
          ),
        ),
        _navBar(nextLabel: 'Complete profile', onNext: _saveFull),
      ],
    );
  }

  /// AppOnboarding section head ("I can offer") — 11/600, .24em, uppercase,
  /// `rgba(255,255,255,.85)`.
  static const TextStyle _sectionStyle = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 11,
    height: 1.3,
    fontWeight: FontWeight.w600,
    letterSpacing: 2.64,
    color: Color(0xD9FFFFFF),
  );

  /// Body copy next to the checkboxes — 13/1.5 white.
  static const TextStyle _bodyText = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 13,
    height: 1.5,
    color: Colors.white,
  );

  Widget _sectionHeading(String label) => Text(label.toUpperCase(), style: _sectionStyle);

  /// Section label with a red `*` when required, "(optional)" otherwise.
  Widget _fieldLabel(BuildContext context, String label, {required bool required}) {
    return Text.rich(
      TextSpan(
        text: label.toUpperCase(),
        style: _sectionStyle,
        children: [
          if (required)
            const TextSpan(
              text: ' *',
              style: TextStyle(color: Ex.live, fontWeight: FontWeight.w700),
            )
          else
            TextSpan(text: '  (optional)', style: Ex.meta.copyWith(fontSize: 11, letterSpacing: 0)),
        ],
      ),
    );
  }

  /// Label-over-underline field (the AppSignIn / AppEnterCode field), with a
  /// red `*` on required labels and a red "Required" once Continue was tried.
  Widget _labeledField(String label, TextEditingController c, {int maxLines = 1, bool required = false}) {
    final missing = required && _showFieldErrors() && c.text.trim().isEmpty;
    const line = UnderlineInputBorder(borderSide: BorderSide(color: Ex.hairline, width: 1.5));
    const errorLine = UnderlineInputBorder(borderSide: BorderSide(color: Ex.live, width: 1.5));
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              text: label.toUpperCase(),
              style: Ex.eyebrow.copyWith(color: Ex.muted),
              children: [
                if (required)
                  const TextSpan(
                    text: ' *',
                    style: TextStyle(color: Ex.live, fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: c,
            maxLines: maxLines,
            keyboardType: maxLines > 1 ? TextInputType.multiline : TextInputType.text,
            // Rebuild so a field's red "Required" clears as soon as it is filled.
            onChanged: missing ? (_) => setState(() {}) : null,
            cursorColor: Ex.gold,
            style: const TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: Colors.white,
            ),
            decoration: InputDecoration(
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: line,
              enabledBorder: line,
              focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Colors.white, width: 1.5)),
              errorBorder: errorLine,
              focusedErrorBorder: errorLine,
              errorText: missing ? 'Required' : null,
              errorStyle: Ex.meta.copyWith(color: Ex.live, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pill at the top of every step saying whether it can be skipped.
class _RequirementBadge extends StatelessWidget {
  const _RequirementBadge({required this.required});

  final bool required;

  @override
  Widget build(BuildContext context) {
    final fg = required ? Colors.white : Ex.muted;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: required ? Ex.red : Colors.transparent,
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          border: Border.all(color: required ? Ex.red : const Color(0xFF4A4A4A)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(required ? Icons.priority_high_rounded : Icons.skip_next_rounded, size: 13, color: fg),
            const SizedBox(width: 4),
            Text(
              required ? 'REQUIRED STEP' : 'OPTIONAL STEP',
              style: TextStyle(
                fontFamily: Cosmic.fontFamily,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 2.2,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// AppOnboarding choice pill: 40px, 13/600, `#4a4a4a` outline when off,
/// filled with [activeColor] (black text) when on. Long labels wrap.
class _ChoicePill extends StatelessWidget {
  const _ChoicePill({
    required this.label,
    required this.selected,
    required this.activeColor,
    required this.onTap,
    this.radio = false,
  });

  final String label;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  /// Single-choice group (announced as a radio rather than a checkbox).
  final bool radio;

  @override
  Widget build(BuildContext context) {
    const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20)));
    return Semantics(
      container: true,
      // Checkbox (or radio, for single-choice groups) named by its label —
      // the same role and name the old CheckboxListTile / RadioListTile had.
      enabled: true,
      checked: selected,
      inMutuallyExclusiveGroup: radio,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: selected ? activeColor : Colors.transparent,
        shape: shape.copyWith(side: BorderSide(color: selected ? activeColor : const Color(0xFF4A4A4A))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: Cosmic.fontFamily,
                  fontSize: 13,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.black : Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Checkbox in the board palette: red when ticked, muted outline when not.
class _BoardCheckbox extends StatelessWidget {
  const _BoardCheckbox({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Checkbox(
      value: value,
      onChanged: onChanged,
      activeColor: Ex.red,
      checkColor: Colors.white,
      side: const BorderSide(color: Ex.muted, width: 1.5),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
    );
  }
}

/// The signed-in email in the underline-field shape; not editable here.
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
              color: Ex.muted,
            ),
          ),
        ),
      ],
    );
  }
}

enum _DotState { done, active, upcoming }

/// Step dot: white with a black tick when done, red when current, a
/// `#4a4a4a` ring when still to come.
class _StepDot extends StatelessWidget {
  const _StepDot({required this.state, required this.label});

  final _DotState state;
  final String label;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color border, Color fg) = switch (state) {
      _DotState.done => (Colors.white, Colors.white, Colors.black),
      _DotState.active => (Ex.red, Ex.red, Colors.white),
      _DotState.upcoming => (Colors.transparent, const Color(0xFF4A4A4A), Ex.muted),
    };
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: bg,
        border: Border.all(color: border),
      ),
      child: state == _DotState.done
          ? Icon(Icons.check_rounded, size: 14, color: fg)
          : Text(
              label,
              style: TextStyle(fontFamily: Cosmic.fontFamily, fontSize: 11, fontWeight: FontWeight.w600, color: fg),
            ),
    );
  }
}
