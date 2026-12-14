import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../data/group_categories.dart';
import '../services/group_thread_repository.dart';
import '../theme/expansion_redesign.dart';

/// Create a community in Firestore `groups_mobile` (open to all; any signed-in user).
///
/// Styled after the Expansion redesign mockup's form (`VIEWS.jobForm`):
/// close bar, headline, `.lbl` labels over `.inp` / `.ta` fields, category
/// `.tags`, block submit pill.
class GroupCreateScreen extends StatefulWidget {
  const GroupCreateScreen({super.key});

  @override
  State<GroupCreateScreen> createState() => _GroupCreateScreenState();
}

class _GroupCreateScreenState extends State<GroupCreateScreen> {
  final _repo = GroupThreadRepository();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _rules = TextEditingController();
  String? _category;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('group_create_started', sourceScreen: 'group_create'));
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _rules.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final n = _name.text.trim();
    if (n.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a community name.')));
      return;
    }
    unawaited(ExpansionAnalytics.log('group_create_submitted', sourceScreen: 'group_create'));
    setState(() => _submitting = true);
    try {
      final id = await _repo.createGroup(
        name: n,
        description: _description.text.trim().isEmpty ? null : _description.text.trim(),
        rulesText: _rules.text.trim().isEmpty ? null : _rules.text.trim(),
        category: _category,
      );
      if (!mounted) return;
      await ExpansionAnalytics.log(
        'group_create_succeeded',
        entityId: id,
        sourceScreen: 'group_create',
      );
      if (!mounted) return;
      // Replace this create screen (instead of go(), which wipes the whole
      // stack and leaves nothing to pop) so the new group's detail sits on top
      // of the Groups tab — back then returns to /groups with the tab view.
      context.pushReplacement('/groups/$id');
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'group_create_failed',
          sourceScreen: 'group_create',
          extra: ExpansionAnalytics.errorExtras(e, code: 'create_group'),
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
    return XrPage(
      child: ListView(
        padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40 + MediaQuery.paddingOf(context).bottom),
        children: [
          const XrBackBar(title: 'Create community', backIcon: 'x'),
          const Text('Let’s start your community', style: TextStyle(fontFamily: Xr.font, fontSize: 24, height: 1.15, fontWeight: FontWeight.w600, color: Colors.white)),
          const SizedBox(height: 6),
          const Text(
            '* Required. This is a public space — anyone signed in can join and start threads.',
            style: Xr.captionPlain,
          ),
          const XrLabel('Community name *'),
          XrInput(
            controller: _name,
            hint: 'e.g. Austin Alumni Founders',
            textCapitalization: TextCapitalization.words,
          ),
          const XrLabel('Category'),
          XrTags(
            children: [
              for (final c in kGroupCategories)
                XrTag(c, on: _category == c, onTap: () => setState(() => _category = _category == c ? null : c)),
            ],
          ),
          const XrLabel('About'),
          XrTextArea(controller: _description, hint: 'What is this community for?', minLines: 3, maxLines: 6),
          const XrLabel('Rules'),
          XrTextArea(controller: _rules, hint: 'Optional', minLines: 4, maxLines: 8),
          const SizedBox(height: 26),
          XrPill(
            label: 'Create community',
            block: true,
            busy: _submitting,
            onPressed: _submitting ? null : _submit,
          ),
        ],
      ),
    );
  }
}
