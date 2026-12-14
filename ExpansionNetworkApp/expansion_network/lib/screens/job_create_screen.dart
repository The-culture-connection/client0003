import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../services/explore_listings_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/explore_curriculum_skills_multiselect.dart';

class JobCreateScreen extends StatefulWidget {
  const JobCreateScreen({super.key});

  @override
  State<JobCreateScreen> createState() => _JobCreateScreenState();
}

class _JobCreateScreenState extends State<JobCreateScreen> {
  final _title = TextEditingController();
  final _company = TextEditingController();
  final _location = TextEditingController();
  final _description = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _repo = ExploreListingsRepository();
  final _users = UserProfileRepository();
  bool _busy = false;
  bool _inPerson = false;
  String? _industry;
  final Set<String> _skillsSeeking = {};
  String? _expandedSeekingCategory;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('job_create_started', sourceScreen: 'job_create'));
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _company.dispose();
    _location.dispose();
    _description.dispose();
    super.dispose();
  }

  void _toggleSeekingCategory(String title) {
    setState(() {
      _expandedSeekingCategory = _expandedSeekingCategory == title ? null : title;
    });
  }

  void _toggleSeekingSkill(String skill) {
    if (_skillsSeeking.contains(skill)) {
      setState(() => _skillsSeeking.remove(skill));
      unawaited(
        ExpansionAnalytics.log(
          'job_skills_seeking_toggled',
          sourceScreen: 'job_create',
          extra: <String, Object?>{'skill': skill, 'selected': false},
        ),
      );
      return;
    }
    if (_skillsSeeking.length >= ExploreListingsRepository.maxSkillsPerListing) {
      unawaited(
        ExpansionAnalytics.log(
          'job_skills_cap_reached',
          sourceScreen: 'job_create',
          extra: <String, Object?>{'cap': ExploreListingsRepository.maxSkillsPerListing},
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('At most ${ExploreListingsRepository.maxSkillsPerListing} skills per job.'),
        ),
      );
      return;
    }
    setState(() => _skillsSeeking.add(skill));
    unawaited(
      ExpansionAnalytics.log(
        'job_skills_seeking_toggled',
        sourceScreen: 'job_create',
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
    if (_skillsSeeking.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select at least one skill you are seeking.')),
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

    unawaited(ExpansionAnalytics.log('job_create_submitted', sourceScreen: 'job_create'));
    setState(() => _busy = true);
    try {
      final jobId = await _repo.createJob(
        title: _title.text.trim(),
        skillsSeeking: _skillsSeeking.toList(),
        company: _company.text.trim().isEmpty ? null : _company.text.trim(),
        location: locText,
        locationMode: locMode,
        industry: _industry!,
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
      );
      if (mounted) {
        await ExpansionAnalytics.log(
          'job_create_succeeded',
          entityId: jobId,
          sourceScreen: 'job_create',
        );
        if (!mounted) return;
        context.pop();
        showXrToast(context, 'Job posted.');
      }
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'job_create_failed',
          sourceScreen: 'job_create',
          extra: ExpansionAnalytics.errorExtras(e, code: 'create_job'),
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
            XrBackBar(title: 'Post a job', backIcon: 'x', onBack: () => context.pop()),
            Text('Let’s create your job post', style: Xr.headline.copyWith(fontSize: 24)),
            const SizedBox(height: 6),
            const Text('* Required.', style: Xr.captionPlain),
            const XrLabel('Job title *'),
            XrInput(
              controller: _title,
              validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
            ),
            ExploreCurriculumSkillsMultiselect(
              sectionTitle: 'Skills you want *',
              sectionHint:
                  'Expand a category and check every skill this role needs — same curriculum list as onboarding. You can pick more than one.',
              selectedSkills: _skillsSeeking,
              expandedCategoryTitle: _expandedSeekingCategory,
              onCategoryHeaderTap: _toggleSeekingCategory,
              onSkillToggle: _toggleSeekingSkill,
              maxSkills: ExploreListingsRepository.maxSkillsPerListing,
            ),
            const XrLabel('Company'),
            XrInput(controller: _company, hint: 'Optional', textCapitalization: TextCapitalization.words),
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
              const Text('This job will show as Remote.', style: Xr.captionPlain),
            const XrLabel('Description'),
            XrTextArea(controller: _description, hint: 'Optional', minLines: 4, maxLines: 5),
            const SizedBox(height: 26),
            XrPill(
              label: 'Post job',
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
