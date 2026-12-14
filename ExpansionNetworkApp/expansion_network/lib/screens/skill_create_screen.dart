import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../services/explore_listings_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/explore_curriculum_skills_multiselect.dart';

class SkillCreateScreen extends StatefulWidget {
  const SkillCreateScreen({super.key});

  @override
  State<SkillCreateScreen> createState() => _SkillCreateScreenState();
}

class _SkillCreateScreenState extends State<SkillCreateScreen> {
  final _title = TextEditingController();
  final _summary = TextEditingController();
  final _location = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _repo = ExploreListingsRepository();
  final _users = UserProfileRepository();
  bool _busy = false;
  bool _inPerson = false;
  String? _industry;
  final Set<String> _skillsOffering = {};
  String? _expandedOfferingCategory;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('skill_listing_create_started', sourceScreen: 'skill_listing_create'));
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _summary.dispose();
    _location.dispose();
    super.dispose();
  }

  void _toggleOfferingCategory(String title) {
    setState(() {
      _expandedOfferingCategory = _expandedOfferingCategory == title ? null : title;
    });
  }

  void _toggleOfferingSkill(String skill) {
    if (_skillsOffering.contains(skill)) {
      setState(() => _skillsOffering.remove(skill));
      unawaited(
        ExpansionAnalytics.log(
          'skill_offering_toggled',
          sourceScreen: 'skill_listing_create',
          extra: <String, Object?>{'skill': skill, 'selected': false},
        ),
      );
      return;
    }
    if (_skillsOffering.length >= ExploreListingsRepository.maxSkillsPerListing) {
      unawaited(
        ExpansionAnalytics.log(
          'job_skills_cap_reached',
          sourceScreen: 'skill_listing_create',
          extra: <String, Object?>{'cap': ExploreListingsRepository.maxSkillsPerListing},
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('At most ${ExploreListingsRepository.maxSkillsPerListing} skills per listing.'),
        ),
      );
      return;
    }
    setState(() => _skillsOffering.add(skill));
    unawaited(
      ExpansionAnalytics.log(
        'skill_offering_toggled',
        sourceScreen: 'skill_listing_create',
        extra: <String, Object?>{'skill': skill, 'selected': true},
      ),
    );
  }

  Future<void> _onLocationModeChanged(Set<bool> selected) async {
    final inPerson = selected.contains(true);
    setState(() => _inPerson = inPerson);
    if (inPerson) {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && _location.text.trim().isEmpty) {
        final line = await _users.getCityStateLineForUser(uid);
        if (mounted && line != null) {
          setState(() => _location.text = line);
        }
      }
    } else {
      setState(() => _location.clear());
    }
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_industry == null || _industry!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Select an industry.')));
      return;
    }
    if (_skillsOffering.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one skill you are offering.')),
      );
      return;
    }
    final locMode = _inPerson ? 'in_person' : 'remote';
    final locText = _inPerson ? _location.text.trim() : 'Remote';
    if (_inPerson && locText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a location or update your profile city/state.')),
      );
      return;
    }

    unawaited(ExpansionAnalytics.log('skill_listing_create_submitted', sourceScreen: 'skill_listing_create'));
    setState(() => _busy = true);
    try {
      final listingId = await _repo.createSkillListing(
        title: _title.text.trim(),
        skillsOffering: _skillsOffering.toList(),
        summary: _summary.text.trim().isEmpty ? null : _summary.text.trim(),
        location: locText,
        locationMode: locMode,
        industry: _industry!,
      );
      if (mounted) {
        await ExpansionAnalytics.log(
          'skill_listing_create_succeeded',
          entityId: listingId,
          sourceScreen: 'skill_listing_create',
        );
        if (!mounted) return;
        context.pop();
        showXrToast(context, 'Skill listing posted.');
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'skill_listing_create_failed',
          sourceScreen: 'skill_listing_create',
          extra: ExpansionAnalytics.errorExtras(e, code: 'create_skill_listing'),
        ),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return XrPage(
      child: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
          children: [
            XrBackBar(title: 'Offer a skill', backIcon: 'x', onBack: () => context.pop()),
            Text('Let’s create your skill listing', style: Xr.headline.copyWith(fontSize: 24)),
            const SizedBox(height: 6),
            const Text('* Required.', style: Xr.captionPlain),
            const XrLabel('Headline *'),
            XrInput(
              controller: _title,
              hint: 'e.g. Pitch deck design, SQL tutoring',
              validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
            ),
            ExploreCurriculumSkillsMultiselect(
              sectionTitle: 'Skills you offer *',
              sectionHint:
                  'Expand a category and check every skill you are offering — same curriculum list as onboarding. You can pick more than one.',
              selectedSkills: _skillsOffering,
              expandedCategoryTitle: _expandedOfferingCategory,
              onCategoryHeaderTap: _toggleOfferingCategory,
              onSkillToggle: _toggleOfferingSkill,
              maxSkills: ExploreListingsRepository.maxSkillsPerListing,
            ),
            const XrLabel('Industry *'),
            ExplorePostingIndustryField(
              value: _industry,
              onChanged: (v) => setState(() => _industry = v),
            ),
            const XrLabel('Workplace *'),
            XrSegments(
              labels: const ['Remote', 'In person'],
              index: _inPerson ? 1 : 0,
              onSelect: (i) => _onLocationModeChanged({i == 1}),
            ),
            const SizedBox(height: 10),
            if (_inPerson)
              XrInput(
                controller: _location,
                hint: 'Prefilled from your city & state — edit if needed',
                textCapitalization: TextCapitalization.words,
                validator: (v) => (_inPerson && (v == null || v.trim().isEmpty)) ? 'Required for in person' : null,
              )
            else
              const Text('This listing will show as Remote.', style: Xr.captionPlain),
            const XrLabel('Summary'),
            XrTextArea(controller: _summary, hint: 'What you offer, availability, etc.', minLines: 4, maxLines: 5),
            const SizedBox(height: 26),
            XrPill(
              label: 'Post skill',
              block: true,
              busy: _busy,
              onPressed: _busy ? null : _submit,
            ),
          ],
        ),
      ),
    );
  }
}
