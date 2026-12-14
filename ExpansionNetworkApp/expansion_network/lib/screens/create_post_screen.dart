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
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('feed_post_compose_started', sourceScreen: 'feed_post_compose'));
    });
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


  @override
  Widget build(BuildContext context) {
    // Claude Design "Current app style" › AppCreatePost.dc.html.
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: 'Back',
                          icon: const Icon(Icons.close, size: 22, color: Colors.white),
                          onPressed: _saving
                              ? null
                              : () => context.canPop() ? context.pop() : context.go('/home'),
                        ),
                      ),
                      const Spacer(),
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: ExPill(
                          label: 'Post',
                          height: 36,
                          expand: false,
                          busy: _saving,
                          onPressed: _saving ? null : _submit,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 40),
                    children: [
                      Text(
                        'Post to the board',
                        style: Ex.screenTitle.copyWith(fontSize: 27, letterSpacing: 0.27),
                      ),
                      const SizedBox(height: 22),
                      Text('Details'.toUpperCase(), style: Ex.eyebrow.copyWith(color: Ex.muted)),
                      const SizedBox(height: 6),
                      TextField(
                        controller: _details,
                        maxLines: 8,
                        minLines: 3,
                        enabled: !_saving,
                        cursorColor: Ex.gold,
                        style: _CP.input,
                        decoration: InputDecoration(
                          hintText: 'What would you like to share?',
                          hintStyle: _CP.input.copyWith(color: const Color(0x59FFFFFF)),
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          border: _CP.line,
                          enabledBorder: _CP.line,
                          disabledBorder: _CP.line,
                          focusedBorder: const UnderlineInputBorder(
                            borderSide: BorderSide(color: Colors.white, width: 1.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (_pickedImage == null)
                        _PhotoSlot(onTap: _saving ? null : _pickImage)
                      else
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            ClipRRect(
                              borderRadius: Ex.cardRadius,
                              child: _pickedPreviewBytes != null
                                  ? Image.memory(_pickedPreviewBytes!, fit: BoxFit.cover)
                                  : const SizedBox(
                                      height: 200,
                                      child: Center(child: CircularProgressIndicator(color: Colors.white)),
                                    ),
                            ),
                            ExTextLink(
                              label: 'Remove image',
                              center: false,
                              onTap: _clearImage,
                            ),
                          ],
                        ),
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
}

abstract final class _CP {
  /// Details textarea — 14px white.
  static const TextStyle input = TextStyle(
    fontFamily: Cosmic.fontFamily,
    fontSize: 14,
    color: Colors.white,
  );

  static const UnderlineInputBorder line = UnderlineInputBorder(
    borderSide: BorderSide(color: Ex.hairline, width: 1.5),
  );
}

/// "Add a photo" slot: 110px, 1px dashed `.26` stadium over the `.06` fill,
/// 12/600 label at `.45`.
class _PhotoSlot extends StatelessWidget {
  const _PhotoSlot({required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Add a photo',
      child: Material(
        color: Ex.slot,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: CustomPaint(
            painter: const _DashedStadiumPainter(color: Ex.hairline),
            child: const SizedBox(
              height: 110,
              width: double.infinity,
              child: Center(
                child: Text(
                  'Add a photo',
                  style: TextStyle(
                    fontFamily: Cosmic.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Ex.faint,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedStadiumPainter extends CustomPainter {
  const _DashedStadiumPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(0.5);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    const dash = 3.0;
    const gap = 3.0;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedStadiumPainter oldDelegate) => oldDelegate.color != color;
}
