import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../analytics/expansion_analytics.dart';
import '../router/feed_post_navigation.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';

/// Create a community feed post: description and optional image (no separate title/category in UI).
class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({super.key});

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  static const int _maxImageBytes = 10 * 1024 * 1024;

  final _details = TextEditingController();
  final _posts = FeedPostsRepository();
  final _users = UserProfileRepository();
  final _picker = ImagePicker();

  bool _saving = false;
  XFile? _pickedImage;
  Uint8List? _pickedPreviewBytes;

  /// Author row (the signed-in member).
  String _myName = '';
  String? _myPhoto;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('feed_post_compose_started', sourceScreen: 'feed_post_compose'));
    });
    unawaited(_loadMe());
  }

  Future<void> _loadMe() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;
    try {
      final d = await _users.getUserDoc(u.uid);
      if (!mounted) return;
      final fn = _s(d?['first_name']) ?? _s(d?['firstName']);
      final ln = _s(d?['last_name']) ?? _s(d?['lastName']);
      final combined = '${fn ?? ''} ${ln ?? ''}'.trim();
      setState(() {
        _myName = combined.isNotEmpty ? combined : (u.displayName ?? u.email ?? 'Member');
        _myPhoto = _s(d?['photo_url']) ?? u.photoURL;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_saving) return;
    try {
      final x = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 2048, maxHeight: 2048, imageQuality: 88);
      if (x == null) return;
      final len = await x.length();
      if (len > _maxImageBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Image must be 10MB or smaller.')),
          );
        }
        return;
      }
      final bytes = await x.readAsBytes();
      setState(() {
        _pickedImage = x;
        _pickedPreviewBytes = bytes;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open photo library: $e')),
        );
      }
    }
  }

  void _clearImage() {
    if (_saving) return;
    setState(() {
      _pickedImage = null;
      _pickedPreviewBytes = null;
    });
  }

  Future<String?> _uploadImage() async {
    final x = _pickedImage;
    if (x == null) return null;
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) throw StateError('Not signed in');

    final safeName = x.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final objectName = '${DateTime.now().millisecondsSinceEpoch}_$safeName';
    final ref = FirebaseStorage.instance.ref().child('feed_posts/member_uploads/$uid/$objectName');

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

  String? _validateBody() {
    final d = _details.text.trim();
    final hasImage = _pickedImage != null;
    if (d.isEmpty && !hasImage) {
      return 'Add a description or a photo';
    }
    return null;
  }

  Future<void> _submit() async {
    final bodyErr = _validateBody();
    if (bodyErr != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(bodyErr)));
      return;
    }
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'feed_post_create_blocked_suspended')) {
      return;
    }

    unawaited(ExpansionAnalytics.log('feed_post_create_submitted', sourceScreen: 'feed_post_compose'));
    setState(() => _saving = true);
    try {
      await _users.assertCallerNotContentSuspended();
      String? imageUrl;
      if (_pickedImage != null) {
        imageUrl = await _uploadImage();
      }

      final data = await _users.getUserDoc(uid);
      final fn = _s(data?['first_name']) ?? _s(data?['firstName']);
      final ln = _s(data?['last_name']) ?? _s(data?['lastName']);
      final combined = '${fn ?? ''} ${ln ?? ''}'.trim();
      final authorName = combined.isNotEmpty
          ? combined
          : (FirebaseAuth.instance.currentUser?.email ?? 'Member');

      final details = _details.text.trim();
      final title = (details.isEmpty && _pickedImage != null) ? 'Photo' : '';

      final id = await _posts.createPost(
        postCategory: 'General',
        postTitle: title,
        postDetails: details,
        authorName: authorName,
        imageUrl: imageUrl,
      );
      unawaited(ExpansionAnalytics.log(
        'feed_post_create_succeeded',
        entityId: id,
        sourceScreen: 'feed_post_compose',
      ));
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/home');
      }
      pushFeedPostDetail(context, id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not post: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _s(dynamic v) => v is String && v.trim().isNotEmpty ? v.trim() : null;

  void _close() {
    if (_saving) return;
    context.canPop() ? context.pop() : context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    // Mockup `VIEWS.compose`: x / "New post" / Post pill, author row, bare
    // 16px text area, photo preview card with a remove x. Posts always go to
    // everyone, so "Everyone" is a plain label (no audience picker), and
    // the mockup's member tagging / "Add to" group & location are not
    // supported by the app and are left out.
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final name = _myName.isEmpty ? 'Me' : _myName;
    return XrPage(
      child: ListView(
        padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40 + MediaQuery.paddingOf(context).bottom),
        children: [
          XrBackBar(
            backIcon: 'x',
            title: 'New post',
            onBack: _close,
            trailing: XrPill(label: 'Post', small: true, busy: _saving, onPressed: _saving ? null : _submit),
          ),
          Row(
            children: [
              XrAvatar(photoUrl: _myPhoto, name: name, seed: uid, size: XrAvatarSize.sm),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _myName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: Xr.font, fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    const XrTag('Everyone', icon: 'globe', compact: true),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          IgnorePointer(
            ignoring: _saving,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 130),
              child: XrTextArea(
                controller: _details,
                hint: 'What do you want to share?',
                bare: true,
                minLines: 5,
                maxLines: 14,
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_pickedImage == null)
            Semantics(
              button: true,
              label: 'Add a photo',
              child: XrChip(
                onTap: _saving ? null : _pickImage,
                child: const Row(
                  children: [
                    XrIcon('image', size: 18, color: Xr.strong),
                    SizedBox(width: 10),
                    Text('Add a photo', style: TextStyle(fontFamily: Xr.font, fontSize: 13, color: Xr.strong)),
                  ],
                ),
              ),
            )
          else
            Container(
              height: 140,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: const Color(0x0DFFFFFF),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Xr.chipBorder),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_pickedPreviewBytes != null)
                    Image.memory(_pickedPreviewBytes!, fit: BoxFit.cover)
                  else
                    const XrLoading(padding: EdgeInsets.zero),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Semantics(
                      button: true,
                      label: 'Remove image',
                      child: XrIconButton(icon: 'x', size: 30, round: true, tooltip: 'Remove image', onTap: _clearImage),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
