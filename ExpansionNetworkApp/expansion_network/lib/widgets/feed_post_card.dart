import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/feed_post.dart';
import '../profile/profile_utils.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import 'user_profile_modal.dart';

/// Feed post as the mockup's home `.w-post` tile: chip surface, optional
/// 120px image on top, then `.in` (12px) with the author label (xs avatar +
/// name · time), the post text and the `♥ n · n replies` meta line.
/// The heart toggles the like; the author gets a "more" menu with Delete.
class FeedPostCard extends StatelessWidget {
  const FeedPostCard({
    super.key,
    required this.post,
    this.compact = false,
    this.showImage = true,
    this.onOpenPost,
  });

  final FeedPost post;

  /// Clamps the text to a few lines (preview use).
  final bool compact;

  /// When false, [post.imageUrl] is ignored (e.g. home “Recent Activity” preview).
  final bool showImage;
  final VoidCallback? onOpenPost;

  void _openProfile(BuildContext context) {
    if (post.authorId.isEmpty) return;
    showUserProfileModal(context, userId: post.authorId);
  }

  Future<void> _toggleLike(BuildContext context, FeedPostsRepository repo) async {
    try {
      await repo.togglePostLike(post.id);
      unawaited(
        ExpansionAnalytics.log(
          'feed_post_like_toggled',
          entityId: post.id,
          sourceScreen: 'feed_post_card',
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _delete(BuildContext context, FeedPostsRepository repo) async {
    final ok = await confirmDeleteFeedPost(context);
    if (ok != true || !context.mounted) return;
    try {
      await repo.deletePost(post.id);
      unawaited(
        ExpansionAnalytics.log(
          'feed_post_delete_confirmed',
          entityId: post.id,
          sourceScreen: 'feed_post_card',
        ),
      );
      if (context.mounted) showXrToast(context, 'Post deleted');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final isAuthor = me != null && me == post.authorId;
    final repo = FeedPostsRepository();
    final users = UserProfileRepository();
    final onPostTap = onOpenPost ?? () => context.push('/feed/post/${post.id}');
    final img = post.imageUrl?.trim() ?? '';
    final details = post.postDetails.trim();
    final when = formatRelativeTime(post.createdAt);

    Widget label(String name, String? photo) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: post.authorId.isEmpty ? null : () => _openProfile(context),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              XrAvatar(photoUrl: photo, name: name, seed: post.authorId.isEmpty ? post.id : post.authorId, size: XrAvatarSize.xs),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  (when.isEmpty ? name : '$name · $when').toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Xr.wLabel.copyWith(color: const Color(0xB3FFFFFF)),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final author = post.authorId.isEmpty
        ? label(post.authorName, null)
        : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: users.watchUserDoc(post.authorId),
            builder: (context, snap) {
              final data = snap.data?.data();
              final name = data != null ? profileDisplayName(data) : post.authorName;
              final photo = data != null ? profileString(data['photo_url']) : null;
              return label(name, photo);
            },
          );

    final meta = Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          StreamBuilder<bool>(
            stream: repo.watchPostLikedByMe(post.id),
            builder: (context, likedSnap) {
              final liked = likedSnap.data ?? false;
              return StreamBuilder<int>(
                stream: repo.watchPostLikeCount(post.id),
                builder: (context, countSnap) {
                  final n = countSnap.data ?? 0;
                  return Semantics(
                    button: true,
                    label: liked ? 'Unlike post' : 'Like post',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: me == null ? null : () => _toggleLike(context, repo),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            XrIcon('heart', size: 12, stroke: liked ? 2.4 : 1.7, color: liked ? Xr.accentText : Xr.muted),
                            const SizedBox(width: 4),
                            Text('$n', style: Xr.wMeta.copyWith(color: liked ? Xr.accentText : Xr.muted)),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
          StreamBuilder<int>(
            stream: repo.watchReplyCount(post.id),
            builder: (context, snap) {
              final r = snap.data;
              if (r == null) return const SizedBox.shrink();
              return Text(' · $r ${r == 1 ? 'reply' : 'replies'}', style: Xr.wMeta);
            },
          ),
          const Spacer(),
          if (isAuthor)
            Semantics(
              button: true,
              label: 'Post options',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => showXrMenu(
                  context,
                  items: [
                    XrMenuItem(icon: 'x', label: 'Delete post', destructive: true, onTap: () => _delete(context, repo)),
                  ],
                ),
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(10, 4, 0, 4),
                  child: XrIcon('more', size: 18, color: Xr.muted),
                ),
              ),
            ),
        ],
      ),
    );

    return XrTile(
      kind: XrTileKind.post,
      padded: false,
      onTap: onPostTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showImage && img.isNotEmpty)
            SizedBox(
              height: 120,
              child: CachedNetworkImage(
                imageUrl: img,
                fit: BoxFit.cover,
                placeholder: (_, _) => const ColoredBox(
                  color: Color(0x0DFFFFFF),
                  child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Xr.accent))),
                ),
                errorWidget: (_, _, _) => const ColoredBox(
                  color: Color(0x0DFFFFFF),
                  child: Center(child: Text('Could not load image', style: Xr.captionPlain)),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                author,
                if (details.isNotEmpty)
                  Text(
                    details,
                    maxLines: compact ? 4 : null,
                    overflow: compact ? TextOverflow.ellipsis : null,
                    style: Xr.wTitle.copyWith(fontWeight: FontWeight.w500, fontSize: 12.5),
                  ),
                meta,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Delete confirmation as an Xr sheet. Returns true when confirmed.
Future<bool?> confirmDeleteFeedPost(BuildContext context) {
  return showXrSheet<bool>(
    context,
    builder: (ctx) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Delete post?', style: Xr.h2),
        const SizedBox(height: 8),
        const Text('This cannot be undone.', style: Xr.bodyText),
        const SizedBox(height: 22),
        XrPill(label: 'Delete', block: true, onPressed: () => Navigator.of(ctx).pop(true)),
        const SizedBox(height: 10),
        XrPill(label: 'Cancel', kind: XrPillKind.ghost, block: true, onPressed: () => Navigator.of(ctx).pop(false)),
      ],
    ),
  );
}
