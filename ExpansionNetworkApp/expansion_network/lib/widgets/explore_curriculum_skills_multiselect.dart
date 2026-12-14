import 'package:flutter/material.dart';

import '../data/curriculum_onboarding_data.dart';
import '../data/explore_posting_industries.dart';
import '../theme/expansion_redesign.dart';
import 'curriculum_skill_category_card.dart';

/// Onboarding-style expandable categories + tag toggles for Explore job/skill
/// posts, under a `.lbl` label (`VIEWS.jobForm` "Skills you want").
class ExploreCurriculumSkillsMultiselect extends StatelessWidget {
  const ExploreCurriculumSkillsMultiselect({
    super.key,
    required this.sectionTitle,
    required this.sectionHint,
    required this.selectedSkills,
    required this.expandedCategoryTitle,
    required this.onCategoryHeaderTap,
    required this.onSkillToggle,
    this.maxSkills = 30,
  });

  final String sectionTitle;
  final String sectionHint;
  final Set<String> selectedSkills;
  final String? expandedCategoryTitle;
  final void Function(String categoryTitle) onCategoryHeaderTap;
  final void Function(String skill) onSkillToggle;
  final int maxSkills;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        XrLabel(sectionTitle),
        Text(sectionHint, style: Xr.captionPlain.copyWith(height: 1.45)),
        const SizedBox(height: 4),
        Text('Selected: ${selectedSkills.length} of up to $maxSkills', style: Xr.captionPlain),
        const SizedBox(height: 10),
        for (final cat in kCurriculumSkillCategories)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: CurriculumSkillCategoryCard(
              category: cat,
              expanded: expandedCategoryTitle == cat.title,
              selectedSkills: selectedSkills,
              onHeaderTap: () => onCategoryHeaderTap(cat.title),
              onSkillToggle: onSkillToggle,
            ),
          ),
      ],
    );
  }
}

/// Required industry picker for Explore job/skill posts: an `.inp`-styled
/// field that opens an [XrSheet] list of [kExplorePostingIndustries].
class ExplorePostingIndustryField extends StatelessWidget {
  const ExplorePostingIndustryField({super.key, required this.value, required this.onChanged});

  final String? value;
  final ValueChanged<String> onChanged;

  Future<void> _pick(BuildContext context, FormFieldState<String> state) async {
    final picked = await showXrSheet<String>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Industry', textAlign: TextAlign.center, style: Xr.backTitle),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (var i = 0; i < kExplorePostingIndustries.length; i++)
                  XrListRow(
                    title: kExplorePostingIndustries[i],
                    last: i == kExplorePostingIndustries.length - 1,
                    trailing: XrCheck(on: kExplorePostingIndustries[i] == value),
                    onTap: () => Navigator.of(ctx).pop(kExplorePostingIndustries[i]),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (picked != null) {
      state.didChange(picked);
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormField<String>(
      key: ValueKey(value ?? ''),
      initialValue: value,
      validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
      builder: (state) {
        final v = state.value;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _pick(context, state),
          child: InputDecorator(
            isEmpty: v == null || v.isEmpty,
            decoration: XrInput.decoration(hint: 'Select an industry').copyWith(
              errorText: state.errorText,
              suffixIcon: const Padding(
                padding: EdgeInsets.only(right: 12),
                child: XrIcon('chevd', size: 18, color: Xr.muted),
              ),
              suffixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
            ),
            child: Text(v ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: Xr.input),
          ),
        );
      },
    );
  }
}
