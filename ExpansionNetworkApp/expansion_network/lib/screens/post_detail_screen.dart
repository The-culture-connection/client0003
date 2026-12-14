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
import '../widgets/feed_post_card.dart';
import '../widgets/user_profile_modal.dart';

class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({super.key, required this.postId});

  final String postId;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  final _posts = FeedPostsRepository();
  final _users = UserProfileRepository();
  final _replyBody = TextEditingController();
  bool _loading = true;
  bool _replying = false;
  FeedPost? _post;
  String? _error;

  /// Cache for converting `users/{uid}` into a display name.
  /// Used because some older replies may store `author_name` as an email.
  final _authorNameCache = <String, String>{};
  final _resolvingAuthorIds = <String>{};

  /// `null` = reply to the post; otherwise reply to this reply id.
  String? _replyParentId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log(
          'post_detail_started',
          entityId: widget.postId,
          sourceScreen: 'post_detail',
        ),
      );
    });
    _load();
  }

  @override
  void didUpdateWidget(covariant PostDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      // Route param changed; make sure we reload the correct post.
      _replyParentId = null;
      _replying = false;
      _post = null;
      _error = null;
      _loading = true;
      _load();
    }
  }

  @override
  void dispose() {
    _replyBody.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _post = null;
      _replyParentId = null;
      _replying = false;
    });
    try {
      final p = await _posts.getPost(widget.postId);
      if (!mounted) return;
      setState(() {
        _post = p;
        _loading = false;
        if (p == null) _error = 'Post not found.';
      });
      if (p == null) {
        unawaited(
          ExpansionAnalytics.log(
            'post_detail_not_found',
            entityId: widget.postId,
            sourceScreen: 'post_detail',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  static bool _looksLikeEmail(String? s) {
    final v = s?.trim() ?? '';
    return v.contains('@') && v.contains('.');
  }

  String _displayAuthorNameForId(String uid, String fallback) {
    final cached = _authorNameCache[uid];
    if (cached == null || cached.isEmpty) return fallback;
    // Prefer resolving only when the stored string looks wrong (email).
    if (_looksLikeEmail(fallback) || fallback.trim().isEmpty) return cached;
    return fallback;
  }

  void _maybeResolveAuthorId({
    required String uid,
    required String storedAuthorName,
  }) {
    if (uid.isEmpty) return;
    if (_authorNameCache.containsKey(uid)) return;
    if (_resolvingAuthorIds.contains(uid)) return;
    if (!_looksLikeEmail(storedAuthorName)) return;

    _resolvingAuthorIds.add(uid);
    _users.getDisplayNameForUser(uid).then((name) {
      if (!mounted) return;
      setState(() {
        _authorNameCache[uid] = name;
        _resolvingAuthorIds.remove(uid);
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _resolvingAuthorIds.remove(uid));
    });
  }

  void _maybeResolveReplyAuthors(List<FeedPostReply> replies) {
    for (final r in replies) {
      if (r.authorId.isEmpty) continue;
      _maybeResolveAuthorId(
        uid: r.authorId,
        storedAuthorName: r.authorName,
      );
    }
  }

  void _setReplyTarget(String? parentReplyId) {
    setState(() => _replyParentId = parentReplyId);
  }

  Future<void> _sendReply() async {
    final text = _replyBody.text.trim();
    if (text.isEmpty) return;
    setState(() => _replying = true);
    try {
      await _posts.addReply(
        widget.postId,
        text,
        parentReplyId: _replyParentId,
      );
      await ExpansionAnalytics.log(
        'post_reply_submitted',
        entityId: widget.postId,
        sourceScreen: 'post_detail',
        extra: <String, Object?>{'parent_reply_id': _replyParentId ?? ''},
      );
      _replyBody.clear();
      _replyParentId = null;
      if (mounted) FocusScope.of(context).unfocus();
      if (mounted) setState(() {});
    } catch (e) {
      unawaited(
        ExpansionAnalytics.log(
          'post_reply_failed',
          entityId: widget.postId,
          sourceScreen: 'post_detail',
          extra: ExpansionAnalytics.errorExtras(e, code: 'add_reply'),
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Reply failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _replying = false);
    }
  }

  Future<void> _deletePost() async {
    final ok = await confirmDeleteFeedPost(context);
    if (ok != true || !mounted) return;
    try {
      await _posts.deletePost(widget.postId);
      unawaited(
        ExpansionAnalytics.log(
          'feed_post_delete_confirmed',
          entityId: widget.postId,
          sourceScreen: 'post_detail',
        ),
      );
      if (!mounted) return;
      showXrToast(context, 'Post deleted');
      _close();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  void _close() => context.canPop() ? context.pop() : context.go('/feed');

  @override
  Widget build(BuildContext context) {
    // No post-detail screen in the mockup: built from kit parts like the
    // other detail screens — XrBackBar, author row, body, image, like /
    // reply counts, replies as `.chip`s and an XrComposer reply bar.
    final post = _post;
    final me = FirebaseAuth.instance.currentUser?.uid;
    final isAuthor = post != null && me != null && me == post.authorId;
    final replyHint = _replyParentId == null ? 'Write a reply…' : 'Reply to comment…';

    final Widget content;
    if (_loading) {
      content = const XrLoading();
    } else if (_error != null) {
      content = XrEmpty(_error!);
    } else if (post == null) {
      content = const SizedBox.shrink();
    } else {
      content = _buildPost(post);
    }

    return XrPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 24),
              children: [
                XrBackBar(
                  title: 'Post',
                  onBack: _close,
                  trailing: isAuthor
                      ? XrIconButton(
                          icon: 'more',
                          tooltip: 'Post options',
                          onTap: () => showXrMenu(
                            context,
                            items: [
                              XrMenuItem(icon: 'x', label: 'Delete post', destructive: true, onTap: _deletePost),
                            ],
                          ),
                        )
                      : null,
                ),
                content,
              ],
            ),
          ),
          if (post != null && !_loading && _error == null)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_replyParentId != null)
                  Container(
                    color: const Color(0xE6000000),
                    padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
                    child: Row(
                      children: [
                        const Expanded(child: Text('Replying to a comment', style: Xr.captionPlain)),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => setState(() => _replyParentId = null),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Text('Cancel', style: TextStyle(fontFamily: Xr.font, fontSize: 11, fontWeight: FontWeight.w600, color: Xr.accentText)),
                          ),
                        ),
                      ],
                    ),
                  ),
                XrComposer(
                  children: [
                    Expanded(child: XrComposerField(controller: _replyBody, hint: replyHint, enabled: !_replying)),
                    if (_replying)
                      const SizedBox(
                        width: 42,
                        height: 42,
                        child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Xr.accent))),
                      )
                    else
                      XrIconButton(icon: 'send', tooltip: 'Reply', size: 42, round: true, filled: Xr.accent, onTap: _sendReply),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildPost(FeedPost post) {
    final img = post.imageUrl?.trim() ?? '';
    final category = post.postCategory.trim();
    final title = post.postTitle.trim();
    final authorName = _displayAuthorNameForId(post.authorId, post.authorName);
    final openProfile = post.authorId.isEmpty ? null : () => showUserProfileModal(context, userId: post.authorId);

    Widget avatar(String? photo) => XrAvatar(
          photoUrl: photo,
          name: authorName,
          seed: post.authorId.isEmpty ? post.id : post.authorId,
          size: XrAvatarSize.md,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (category.isNotEmpty) ...[
          XrEyebrow(category),
          const SizedBox(height: 10),
        ],
        if (title.isNotEmpty) ...[
          Text(title, style: Xr.h2),
          const SizedBox(height: 16),
        ],
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: openProfile,
          child: Row(
            children: [
              if (post.authorId.isEmpty)
                avatar(null)
              else
                StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: _users.watchUserDoc(post.authorId),
                  builder: (context, snap) {
                    final data = snap.data?.data();
                    return avatar(data != null ? profileString(data['photo_url']) : null);
                  },
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(authorName, style: Xr.listTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(formatRelativeTime(post.createdAt), style: Xr.listSub),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (post.postDetails.trim().isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(post.postDetails, style: Xr.bodyText.copyWith(fontSize: 14, height: 1.55, color: Xr.strong)),
        ],
        if (img.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Xr.rChip),
              border: Border.all(color: Xr.chipBorder),
            ),
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: CachedNetworkImage(
                imageUrl: img,
                fit: BoxFit.cover,
                placeholder: (_, _) => const ColoredBox(color: Color(0x0DFFFFFF), child: XrLoading(padding: EdgeInsets.zero)),
                errorWidget: (_, _, _) => const ColoredBox(
                  color: Color(0x0DFFFFFF),
                  child: Center(child: Text('Could not load image', style: Xr.captionPlain)),
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _PostStatsRow(postId: widget.postId),
        const XrSection('Replies'),
        StreamBuilder<List<FeedPostReply>>(
          stream: _posts.watchReplies(widget.postId),
          builder: (context, snap) {
            if (!snap.hasData) return const XrLoading(padding: EdgeInsets.all(24));
            final flat = snap.data!;
            // Resolve reply authors if stored `author_name` looks like an email.
            _maybeResolveReplyAuthors(flat);
            if (flat.isEmpty) {
              return const Padding(
                padding: EdgeInsets.only(bottom: 16),
                child: Text('No replies yet. Be the first.', style: Xr.bodyText),
              );
            }
            final grouped = _groupReplies(flat);
            final roots = grouped['__root__'] ?? [];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final r in roots)
                  _ReplyBranch(
                    reply: r,
                    grouped: grouped,
                    postId: widget.postId,
                    depth: 0,
                    replyTargetId: _replyParentId,
                    onOpenProfile: (uid) => showUserProfileModal(context, userId: uid),
                    onReply: (id) => _setReplyTarget(id),
                    resolveAuthorName: (reply) => _displayAuthorNameForId(reply.authorId, reply.authorName),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// parent key `__root__` for top-level replies; other keys are parent reply ids.
Map<String, List<FeedPostReply>> _groupReplies(List<FeedPostReply> flat) {
  final m = <String, List<FeedPostReply>>{};
  for (final r in flat) {
    final p = r.parentReplyId;
    final key = (p == null || p.isEmpty) ? '__root__' : p;
    m.putIfAbsent(key, () => []).add(r);
  }
  for (final list in m.values) {
    list.sort((a, b) => (a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
        .compareTo(b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
  }
  return m;
}

class _ReplyBranch extends StatelessWidget {
  const _ReplyBranch({
    required this.reply,
    required this.grouped,
    required this.postId,
    required this.depth,
    required this.replyTargetId,
    required this.onOpenProfile,
    required this.onReply,
    required this.resolveAuthorName,
  });

  final FeedPostReply reply;
  final Map<String, List<FeedPostReply>> grouped;
  final String postId;
  final int depth;
  final String? replyTargetId;
  final void Function(String uid) onOpenProfile;
  final void Function(String replyId) onReply;
  final String Function(FeedPostReply reply) resolveAuthorName;

  @override
  Widget build(BuildContext context) {
    final children = grouped[reply.id] ?? [];
    return Padding(
      padding: EdgeInsets.only(left: depth == 0 ? 0 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: _ReplyTile(
              postId: postId,
              reply: reply,
              targeted: replyTargetId == reply.id,
              authorDisplayName: resolveAuthorName(reply),
              onOpenProfile: onOpenProfile,
              onReplyToThis: () => onReply(reply.id),
            ),
          ),
          for (final c in children)
            _ReplyBranch(
              reply: c,
              grouped: grouped,
              postId: postId,
              depth: depth + 1,
              replyTargetId: replyTargetId,
              onOpenProfile: onOpenProfile,
              onReply: onReply,
              resolveAuthorName: resolveAuthorName,
            ),
        ],
      ),
    );
  }
}

/// Ruled stats row under the post: the like toggle with its count, then the
/// reply count.
class _PostStatsRow extends StatelessWidget {
  const _PostStatsRow({required this.postId});

  final String postId;

  @override
  Widget build(BuildContext context) {
    final repo = FeedPostsRepository();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    const stat = TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500, color: Xr.muted);
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Xr.rowRule), bottom: BorderSide(color: Xr.rowRule)),
      ),
      child: Row(
        children: [
          StreamBuilder<bool>(
            stream: repo.watchPostLikedByMe(postId),
            builder: (context, likedSnap) {
              final liked = likedSnap.data ?? false;
              return StreamBuilder<int>(
                stream: repo.watchPostLikeCount(postId),
                builder: (context, countSnap) {
                  final n = countSnap.data ?? 0;
                  return Semantics(
                    button: true,
                    label: liked ? 'Unlike post' : 'Like post',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: uid == null
                          ? null
                          : () async {
                              try {
                                await repo.togglePostLike(postId);
                                unawaited(
                                  ExpansionAnalytics.log(
                                    'feed_post_like_toggled',
                                    entityId: postId,
                                    sourceScreen: 'post_detail',
                                    extra: const <String, Object?>{'target': 'post'},
                                  ),
                                );
                              } catch (e) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                                }
                              }
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            XrIcon('heart', size: 16, stroke: liked ? 2.4 : 1.7, color: liked ? Xr.accentText : Xr.muted),
                            const SizedBox(width: 6),
                            Text('$n', style: stat.copyWith(color: liked ? Xr.accentText : Colors.white)),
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
            stream: repo.watchReplyCount(postId),
            builder: (context, snap) {
              final r = snap.data;
              if (r == null) return const SizedBox.shrink();
              return Text('  ·  $r ${r == 1 ? 'reply' : 'replies'}', style: stat);
            },
          ),
        ],
      ),
    );
  }
}

/// One reply as a `.chip`: xs avatar + name · time, body, Reply / heart.
class _ReplyTile extends StatelessWidget {
  const _ReplyTile({
    required this.postId,
    required this.reply,
    required this.targeted,
    required this.authorDisplayName,
    required this.onOpenProfile,
    required this.onReplyToThis,
  });

  final String postId;
  final FeedPostReply reply;
  final bool targeted;
  final String authorDisplayName;
  final void Function(String uid) onOpenProfile;
  final VoidCallback onReplyToThis;

  @override
  Widget build(BuildContext context) {
    final repo = FeedPostsRepository();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final openProfile = reply.authorId.isEmpty ? null : () => onOpenProfile(reply.authorId);
    const action = TextStyle(fontFamily: Xr.font, fontSize: 11, fontWeight: FontWeight.w600, color: Xr.muted);
    return XrChip(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: openProfile,
            child: Row(
              children: [
                XrAvatar(
                  name: authorDisplayName,
                  seed: reply.authorId.isEmpty ? reply.id : reply.authorId,
                  size: XrAvatarSize.xs,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: authorDisplayName,
                      style: const TextStyle(fontFamily: Xr.font, fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white),
                      children: [
                        TextSpan(text: ' · ${formatRelativeTime(reply.createdAt)}', style: Xr.captionPlain),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(reply.body, style: Xr.bodyText.copyWith(fontSize: 13, color: Xr.strong)),
          const SizedBox(height: 4),
          Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onReplyToThis,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      XrIcon('reply', size: 13, color: targeted ? Xr.accentText : Xr.muted),
                      const SizedBox(width: 4),
                      Text('Reply', style: action.copyWith(color: targeted ? Xr.accentText : Xr.muted)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 16),
              StreamBuilder<bool>(
                stream: repo.watchReplyLikedByMe(postId, reply.id),
                builder: (context, likedSnap) {
                  final liked = likedSnap.data ?? false;
                  return StreamBuilder<int>(
                    stream: repo.watchReplyLikeCount(postId, reply.id),
                    builder: (context, countSnap) {
                      final n = countSnap.data ?? 0;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: uid == null
                            ? null
                            : () async {
                                try {
                                  await repo.toggleReplyLike(postId, reply.id);
                                  unawaited(
                                    ExpansionAnalytics.log(
                                      'feed_post_like_toggled',
                                      entityId: postId,
                                      sourceScreen: 'post_detail',
                                      extra: <String, Object?>{'target': 'reply', 'reply_id': reply.id},
                                    ),
                                  );
                                } catch (e) {
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
                                  }
                                }
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              XrIcon('heart', size: 13, stroke: liked ? 2.4 : 1.7, color: liked ? Xr.accentText : Xr.muted),
                              const SizedBox(width: 4),
                              Text('$n', style: action.copyWith(color: liked ? Xr.accentText : Xr.muted)),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
