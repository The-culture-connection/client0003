import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/group_categories.dart';
import '../models/group_thread_firestore.dart';
import '../services/group_thread_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/staff_claims.dart';

/// Edit community metadata (`groups_mobile`). Creator or staff (custom claims) only.
///
/// Styled after the Expansion redesign mockup's form (`VIEWS.jobForm`).
class GroupEditScreen extends StatefulWidget {
  const GroupEditScreen({required this.groupId, super.key});

  final String groupId;

  @override
  State<GroupEditScreen> createState() => _GroupEditScreenState();
}

class _GroupEditScreenState extends State<GroupEditScreen> {
  final _repo = GroupThreadRepository();
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _rules = TextEditingController();
  String? _category;
  String _status = 'Open';
  bool _seeded = false;
  bool _saving = false;
  bool _deleting = false;

  static const _statuses = ['Open', 'Closed'];

  @override
  void didUpdateWidget(covariant GroupEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupId != widget.groupId) {
      _seeded = false;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _rules.dispose();
    super.dispose();
  }

  void _seedFrom(FsGroup g) {
    if (_seeded) return;
    _seeded = true;
    _name.text = g.name;
    _description.text = g.description ?? '';
    _rules.text = g.rulesText ?? '';
    _category = (g.category != null && g.category!.isNotEmpty) ? g.category : null;
    _status = g.status == 'Closed' ? 'Closed' : 'Open';
  }

  Future<void> _save() async {
    final n = _name.text.trim();
    if (n.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Name is required.')));
      return;
    }
    setState(() => _saving = true);
    try {
      await _repo.updateGroupMetadata(
        groupId: widget.groupId,
        name: n,
        description: _description.text,
        category: _category ?? '',
        rulesText: _rules.text,
        status: _status,
      );
      if (!mounted) return;
      showXrToast(context, 'Saved.');
      context.pop();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showXrSheet<bool>(
      context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Delete community?', style: Xr.h2),
          const SizedBox(height: 8),
          const Text(
            'This permanently removes the group and all threads and comments. This cannot be undone.',
            style: Xr.bodyText,
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: XrPill(label: 'Cancel', kind: XrPillKind.ghost, block: true, onPressed: () => Navigator.pop(ctx, false)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: XrPill(label: 'Delete', block: true, onPressed: () => Navigator.pop(ctx, true)),
              ),
            ],
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await _repo.deleteGroup(widget.groupId);
      if (!mounted) return;
      context.go('/groups');
      showXrToast(context, 'Community deleted.');
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  /// Field page with the close bar; [children] follow it.
  Widget _page(List<Widget> children) {
    return XrPage(
      child: ListView(
        padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40 + MediaQuery.paddingOf(context).bottom),
        children: [
          const XrBackBar(title: 'Edit community', backIcon: 'x'),
          ...children,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<FsGroup?>(
      stream: _repo.watchGroup(widget.groupId),
      builder: (context, snap) {
        final g = snap.data;
        if (snap.connectionState == ConnectionState.waiting && g == null) {
          return _page(const [XrLoading()]);
        }
        if (g == null) {
          return _page(const [XrEmpty('Group not found.')]);
        }
        _seedFrom(g);

        final uid = FirebaseAuth.instance.currentUser?.uid;
        return FutureBuilder<bool>(
          future: canManageMobileGroup(uid: uid, createdBy: g.createdBy),
          builder: (context, permSnap) {
            if (permSnap.connectionState != ConnectionState.done) {
              return _page(const [XrLoading()]);
            }
            if (permSnap.data != true) {
              return _page(const [XrEmpty('You do not have permission to edit this community.')]);
            }
            final busy = _saving || _deleting;
            return _page([
              const Text(
                'Edit your community',
                style: TextStyle(fontFamily: Xr.font, fontSize: 24, height: 1.15, fontWeight: FontWeight.w600, color: Colors.white),
              ),
              const SizedBox(height: 6),
              const Text('* Required.', style: Xr.captionPlain),
              const XrLabel('Community name *'),
              XrInput(controller: _name, textCapitalization: TextCapitalization.words),
              const XrLabel('Category'),
              XrTags(
                children: [
                  for (final c in kGroupCategories)
                    XrTag(c, on: _category == c, onTap: () => setState(() => _category = _category == c ? null : c)),
                ],
              ),
              const XrLabel('About'),
              XrTextArea(controller: _description, minLines: 4, maxLines: 8),
              const XrLabel('Rules'),
              XrTextArea(controller: _rules, minLines: 4, maxLines: 8),
              const XrLabel('Access'),
              XrSegments(
                labels: _statuses,
                index: _statuses.indexOf(_status),
                onSelect: (i) => setState(() => _status = _statuses[i]),
              ),
              const SizedBox(height: 6),
              Text(
                _status == 'Open' ? 'Anyone signed in can join.' : 'People request to join and an admin approves them.',
                style: Xr.captionPlain,
              ),
              const SizedBox(height: 26),
              XrPill(
                label: 'Save changes',
                block: true,
                busy: _saving,
                onPressed: busy ? null : _save,
              ),
              const SizedBox(height: 12),
              XrPill(
                label: 'Delete community',
                kind: XrPillKind.ghost,
                block: true,
                busy: _deleting,
                onPressed: busy ? null : _delete,
              ),
            ]);
          },
        );
      },
    );
  }
}
