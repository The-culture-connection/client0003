import 'package:flutter/material.dart';

import '../data/curriculum_onboarding_data.dart';
import '../theme/expansion_board.dart';

/// Expandable category + checkboxes (same UX as onboarding), drawn as the
/// Expansion board's glass card (Claude Design "Current app style").
class CurriculumSkillCategoryCard extends StatelessWidget {
  const CurriculumSkillCategoryCard({
    super.key,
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
    return ExGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onHeaderTap,
            borderRadius: Ex.cardRadius,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (picked > 0) ...[
                        ExEyebrow('$picked picked', color: Ex.pink),
                        const SizedBox(height: 4),
                      ],
                      Text(category.title, style: Ex.cardTitle),
                      const SizedBox(height: 6),
                      Text(category.description, style: Ex.meta),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    expanded ? Icons.remove_rounded : Icons.add_rounded,
                    size: 22,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 12),
            const Divider(height: 1, color: Ex.rule),
            const SizedBox(height: 6),
            for (final skill in category.skills)
              CheckboxListTile(
                value: selectedSkills.contains(skill),
                onChanged: (_) => onSkillToggle(skill),
                title: Text(
                  skill,
                  style: const TextStyle(fontFamily: 'Poppins', fontSize: 13, height: 1.35),
                ),
                dense: true,
                activeColor: Ex.red,
                checkColor: Colors.white,
                side: const BorderSide(color: Ex.hairline, width: 1.5),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
              ),
          ],
        ],
      ),
    );
  }
}
