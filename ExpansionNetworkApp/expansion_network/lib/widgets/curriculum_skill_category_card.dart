import 'package:flutter/material.dart';

import '../data/curriculum_onboarding_data.dart';
import '../theme/expansion_redesign.dart';

/// Expandable skill category — the redesign mockup's `.skillcat`
/// (`VIEWS.skills`): icon + title header with an "n picked" count and a
/// chevron, opening onto `.tag` sub-skills that toggle on/off.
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

  /// A mockup icon per curriculum category (fallback `spark`).
  static String iconFor(String title) {
    final t = title.toLowerCase();
    if (t.startsWith('leadership')) return 'star';
    if (t.startsWith('financial')) return 'coin';
    if (t.startsWith('marketing')) return 'mega';
    if (t.startsWith('sales')) return 'trend';
    if (t.startsWith('operations')) return 'brief';
    if (t.startsWith('product')) return 'bag';
    if (t.startsWith('technology')) return 'cpu';
    if (t.startsWith('network')) return 'users';
    return 'spark';
  }

  @override
  Widget build(BuildContext context) {
    final picked = category.skills.where(selectedSkills.contains).length;
    final on = picked > 0;
    final r = BorderRadius.circular(Xr.rChip);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // .skillcat / .skillcat.on
        gradient: on ? Xr.linear(160, const [Color(0x38E41A28), Color(0x08E41A28)]) : Xr.chip,
        borderRadius: r,
        border: Border.all(color: on ? const Color(0xBFE41A28) : Xr.chipBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onHeaderTap,
              child: Semantics(
                button: true,
                expanded: expanded,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 16),
                  child: Row(
                    children: [
                      XrIcon(iconFor(category.title), color: Colors.white),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          category.title,
                          style: const TextStyle(fontFamily: Xr.font, fontSize: 14, fontWeight: FontWeight.w500, color: Colors.white),
                        ),
                      ),
                      const SizedBox(width: 10),
                      if (on) ...[
                        Text('$picked picked', style: Xr.captionPlain),
                        const SizedBox(width: 8),
                      ],
                      AnimatedRotation(
                        turns: expanded ? .5 : 0,
                        duration: const Duration(milliseconds: 150),
                        child: const XrIcon('chevd', size: 18, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (category.description.isNotEmpty) ...[
                    Text(category.description, style: Xr.captionPlain.copyWith(height: 1.45)),
                    const SizedBox(height: 12),
                  ],
                  XrTags(
                    children: [
                      for (final skill in category.skills)
                        _SkillTag(
                          label: skill,
                          on: selectedSkills.contains(skill),
                          onTap: () => onSkillToggle(skill),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// `.tag` sub-skill with the mockup's check icon when picked; announced as a
/// checkbox (the role the old CheckboxListTile had). Drawn here rather than
/// with [XrTag] because curriculum skill names run long and must wrap, not
/// ellipsize.
class _SkillTag extends StatelessWidget {
  const _SkillTag({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(18);
    return Semantics(
      container: true,
      checked: on,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 11),
            decoration: BoxDecoration(
              color: on ? const Color(0x38E41A28) : const Color(0x0AFFFFFF),
              borderRadius: r,
              border: Border.all(color: on ? const Color(0xCCE41A28) : Xr.chipBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (on) ...[
                  const XrIcon('check', size: 12, stroke: 2.6, color: Colors.white),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(fontFamily: Xr.font, fontSize: 11, height: 1.35, color: on ? Colors.white : Xr.strong),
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
