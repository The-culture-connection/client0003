import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../router/feed_post_navigation.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';

/// The shell's "+" sheet (mockup `sheet()` quick post). Post publishes a
/// text post right here through the same path as the full composer; Job,
/// Skill and Event open their real forms. No @mentions or audience picker —
/// the app has neither, and every post goes to all of Expansion.
Future<void> showExpansionCreateSheet(BuildContext context) {
  unawaited(ExpansionAnalytics.log('create_sheet_opened', sourceScreen: 'main_shell'));
  return showXrSheet<void>(context, builder: (_) => const _CreateSheet());
}

enum _Kind {
  post('Post', 'msg', '/feed/post/create'),
  job('Job', 'brief', '/explore/jobs/create'),
  skill('Skill', 'swap', '/explore/skills/create'),
  event('Event', 'cal', '/events/create');

  const _Kind(this.label, this.icon, this.route);
  final String label;
  final String icon;
  final String route;
}

class _CreateSheet extends StatefulWidget {
  const _CreateSheet();

  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final _text = TextEditingController();
  final _users = UserProfileRepository();
  final _posts = FeedPostsRepository();
  _Kind _kind = _Kind.post;
  bool _saving = false;
  String _name = '';
  String? _photo;

  @override
  void initState() {
    super.initState();
    unawaited(_loadMe());
    _text.addListener(() => setState(() {}));
  }

  Future<void> _loadMe() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    try {
      final d = await _users.getUserDoc(u.uid);
      if (!mounted) return;
      final fn = (d?['first_name'] as String?)?.trim() ?? '';
      final ln = (d?['last_name'] as String?)?.trim() ?? '';
      setState(() {
        _name = '$fn $ln'.trim().isEmpty ? (u.displayName ?? u.email ?? 'Member') : '$fn $ln'.trim();
        _photo = (d?['photo_url'] as String?) ?? u.photoURL;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// "More options" / expand: the full form for the selected type.
  Future<void> _openFull() async {
    unawaited(ExpansionAnalytics.log(
      'create_sheet_full_editor_opened',
      sourceScreen: 'main_shell',
      extra: <String, Object?>{'kind': _kind.name},
    ));
    final nav = GoRouter.of(context);
    Navigator.of(context).pop();
    if (_kind == _Kind.event &&
        await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'events_feed_create_blocked_suspended')) {
      return;
    }
    unawaited(nav.push(_kind.route));
  }

  Future<void> _quickPost() async {
    final details = _text.text.trim();
    if (details.isEmpty || _saving) return;
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'feed_post_create_blocked_suspended')) {
      return;
    }
    unawaited(ExpansionAnalytics.log('feed_post_create_submitted', sourceScreen: 'create_sheet'));
    setState(() => _saving = true);
    try {
      final id = await _posts.createPost(
        postCategory: 'General',
        postTitle: '',
        postDetails: details,
        authorName: _name.isEmpty ? 'Member' : _name,
      );
      unawaited(ExpansionAnalytics.log('feed_post_create_succeeded', entityId: id, sourceScreen: 'create_sheet'));
      if (!mounted) return;
      final root = Navigator.of(context, rootNavigator: true).context;
      Navigator.of(context).pop();
      if (!root.mounted) return;
      showXrToast(root, 'Posted to Expansion');
      pushFeedPostDetail(root, id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Could not post: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = switch (_kind) {
      _Kind.post => 'Share a win, ask the network, drop a resource…',
      _Kind.job => 'Hiring? The job form takes the title, type, pay and how to reach you.',
      _Kind.skill => 'Offer a skill — the form takes what you offer, your rate and whether you’re open to swaps.',
      _Kind.event => 'Hosting something? The event form takes the date, place and details.',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            children: [
              XrAvatar(photoUrl: _photo, name: _name.isEmpty ? 'Me' : _name, seed: FirebaseAuth.instance.currentUser?.uid, size: XrAvatarSize.sm),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quick post', style: TextStyle(fontFamily: Xr.font, fontWeight: FontWeight.w600, fontSize: 14, color: Colors.white)),
                    Text('to Expansion · everyone', style: Xr.captionPlain),
                  ],
                ),
              ),
              XrIconButton(icon: 'expand', tooltip: 'Open full editor', onTap: _openFull),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final k in _Kind.values)
                XrTag(k.label, icon: k.icon, on: _kind == k, onTap: () => setState(() => _kind = k)),
            ],
          ),
        ),
        if (_kind == _Kind.post)
          XrTextArea(controller: _text, hint: placeholder, autofocus: true, maxLength: 2000)
        else
          XrChip(child: Text(placeholder, style: Xr.bodyText)),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(
            children: [
              if (_kind == _Kind.post) XrIconButton(icon: 'image', tooltip: 'Add a photo', onTap: _openFull),
              const Spacer(),
              XrPill(label: 'More options', kind: XrPillKind.ghost, small: true, onPressed: _openFull),
              const SizedBox(width: 12),
              if (_kind == _Kind.post)
                XrPill(label: 'Post', small: true, busy: _saving, onPressed: _text.text.trim().isEmpty ? null : _quickPost)
              else
                XrPill(label: 'Open form', small: true, onPressed: _openFull),
            ],
          ),
        ),
      ],
    );
  }
}
