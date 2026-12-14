import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/feed_post.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/relative_time.dart';
import '../widgets/poster_profile_avatar.dart';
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

  @override
  Widget build(BuildContext context) {
    // Claude Design "Current app style" › AppPostDetail.dc.html.
    final post = _post;
    final replyHint = _replyParentId == null
        ? 'Write a reply…'
        : 'Reply to comment…';

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            children: [
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                  child: Row(
                    children: [
                      ExBackButton(
                        onTap: () =>
                            context.canPop() ? context.pop() : context.go('/feed'),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator(color: Colors.white))
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(_error!, style: Ex.lede, textAlign: TextAlign.center),
                            ),
                          )
                        : post == null
                            ? const SizedBox.shrink()
                            : Column(
                                children: [
                                  Expanded(
                                    child: ListView(
                                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                                      children: [
                                        if (post.postCategory.trim().isNotEmpty) ...[
                                          ExEyebrow(post.postCategory.trim(), color: Ex.tealLight),
                                          const SizedBox(height: 8),
                                        ],
                                        if (post.postTitle.trim().isNotEmpty) ...[
                                          Text(post.postTitle.trim(), style: _PD.title),
                                          const SizedBox(height: 18),
                                        ] else if (post.postCategory.trim().isNotEmpty)
                                          const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            PosterProfileAvatar(
                                              userId: post.authorId,
                                              displayNameHint: post.authorName,
                                              radius: 20,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: InkWell(
                                                onTap: post.authorId.isEmpty
                                                    ? null
                                                    : () => showUserProfileModal(context, userId: post.authorId),
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      _displayAuthorNameForId(post.authorId, post.authorName),
                                                      style: _PD.authorName,
                                                    ),
                                                    Text(
                                                      formatRelativeTime(post.createdAt),
                                                      style: _PD.authorMeta,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (post.postDetails.trim().isNotEmpty) ...[
                                          const SizedBox(height: 16),
                                          Text(post.postDetails, style: _PD.body),
                                        ],
                                        if (post.imageUrl != null && post.imageUrl!.trim().isNotEmpty) ...[
                                          const SizedBox(height: 16),
                                          ClipRRect(
                                            borderRadius: Ex.cardRadius,
                                            child: AspectRatio(
                                              aspectRatio: 4 / 3,
                                              child: Image.network(
                                                post.imageUrl!.trim(),
                                                fit: BoxFit.cover,
                                                loadingBuilder: (context, child, progress) {
                                                  if (progress == null) return child;
                                                  return Container(
                                                    color: Ex.slot,
                                                    child: const Center(
                                                      child: SizedBox(
                                                        width: 28,
                                                        height: 28,
                                                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                                      ),
                                                    ),
                                                  );
                                                },
                                                errorBuilder: (_, __, ___) => Container(
                                                  color: Ex.slot,
                                                  padding: const EdgeInsets.all(16),
                                                  child: const Center(
                                                    child: Text('Could not load image', style: Ex.meta),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 18),
                                        _PostLikeRow(postId: widget.postId),
                                        const SizedBox(height: 20),
                                        Text('Replies'.toUpperCase(), style: _PD.sectionLabel),
                                        const SizedBox(height: 12),
                                        StreamBuilder<List<FeedPostReply>>(
                                          stream: _posts.watchReplies(widget.postId),
                                          builder: (context, snap) {
                                            if (!snap.hasData) {
                                              return const Padding(
                                                padding: EdgeInsets.all(24),
                                                child: Center(child: CircularProgressIndicator(color: Colors.white)),
                                              );
                                            }
                                            final flat = snap.data!;
                                            // Resolve reply authors if stored `author_name` looks like an email.
                                            _maybeResolveReplyAuthors(flat);
                                            if (flat.isEmpty) {
                                              return const Padding(
                                                padding: EdgeInsets.only(bottom: 16),
                                                child: Text('No replies yet. Be the first.', style: _PD.replyBody),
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
                                                    onOpenProfile: (uid) => showUserProfileModal(context, userId: uid),
                                                    onReply: (id) => _setReplyTarget(id),
                                                    resolveAuthorName: (reply) => _displayAuthorNameForId(reply.authorId, reply.authorName),
                                                  ),
                                              ],
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    decoration: const BoxDecoration(
                                      color: Color(0xEB000000),
                                      border: Border(top: BorderSide(color: Ex.rule)),
                                    ),
                                    child: SafeArea(
                                      top: false,
                                      minimum: const EdgeInsets.only(bottom: 16),
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                          children: [
                                            if (_replyParentId != null)
                                              Padding(
                                                padding: const EdgeInsets.only(bottom: 8),
                                                child: Row(
                                                  children: [
                                                    const Expanded(
                                                      child: Text('Replying to a comment', style: Ex.meta),
                                                    ),
                                                    TextButton(
                                                      onPressed: () => setState(() => _replyParentId = null),
                                                      style: TextButton.styleFrom(
                                                        foregroundColor: Colors.white,
                                                        textStyle: _PD.action,
                                                      ),
                                                      child: const Text('Cancel'),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            Row(
                                              crossAxisAlignment: CrossAxisAlignment.end,
                                              children: [
                                                Expanded(
                                                  child: TextField(
                                                    controller: _replyBody,
                                                    minLines: 1,
                                                    maxLines: 4,
                                                    cursorColor: Ex.gold,
                                                    style: _PD.input,
                                                    decoration: InputDecoration(
                                                      hintText: replyHint,
                                                      hintStyle: _PD.input.copyWith(color: const Color(0x59FFFFFF)),
                                                      filled: false,
                                                      isDense: true,
                                                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                                      border: _PD.line,
                                                      enabledBorder: _PD.line,
                                                      focusedBorder: const UnderlineInputBorder(
                                                        borderSide: BorderSide(color: Colors.white, width: 1.5),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                ExPill(
                                                  label: 'Reply',
                                                  height: 40,
                                                  expand: false,
                                                  busy: _replying,
                                                  onPressed: _replying ? null : _sendReply,
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Text styles from AppPostDetail.dc.html.
abstract final class _PD {
  static const String _f = Cosmic.fontFamily;
  static const Color _body = Color(0xCCFFFFFF); // rgba(255,255,255,.8)

  /// h1 — 23/600, 1.15, .01em.
  static const TextStyle title = TextStyle(
    fontFamily: _f,
    fontSize: 23,
    height: 1.15,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.23,
    color: Colors.white,
  );

  static const TextStyle authorName = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    fontWeight: FontWeight.w700,
    color: Colors.white,
  );

  static const TextStyle authorMeta = TextStyle(
    fontFamily: _f,
    fontSize: 11,
    color: Ex.muted,
  );

  /// Post body — 14/1.55, .8 white.
  static const TextStyle body = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    height: 1.55,
    color: _body,
  );

  /// Stats row — 12/600 muted, counts in white.
  static const TextStyle stat = TextStyle(
    fontFamily: _f,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: Ex.muted,
  );

  /// "REPLIES" — 11/600, .24em, .85 white.
  static const TextStyle sectionLabel = TextStyle(
    fontFamily: _f,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 2.64,
    color: Color(0xD9FFFFFF),
  );

  static const TextStyle replyName = TextStyle(
    fontFamily: _f,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    color: Colors.white,
  );

  static const TextStyle replyBody = TextStyle(
    fontFamily: _f,
    fontSize: 13,
    height: 1.5,
    color: _body,
  );

  /// Small reply actions (Reply / like count / Cancel).
  static const TextStyle action = TextStyle(
    fontFamily: _f,
    fontSize: 11,
    fontWeight: FontWeight.w600,
    color: Ex.muted,
  );

  static const TextStyle input = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: Colors.white,
  );

  static const UnderlineInputBorder line = UnderlineInputBorder(
    borderSide: BorderSide(color: Ex.hairline, width: 1.5),
  );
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
    required this.onOpenProfile,
    required this.onReply,
    required this.resolveAuthorName,
  });

  final FeedPostReply reply;
  final Map<String, List<FeedPostReply>> grouped;
  final String postId;
  final int depth;
  final void Function(String uid) onOpenProfile;
  final void Function(String replyId) onReply;
  final String Function(FeedPostReply reply) resolveAuthorName;

  @override
  Widget build(BuildContext context) {
    final children = grouped[reply.id] ?? [];
    return Padding(
      padding: EdgeInsets.only(left: depth * 14.0, bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReplyTile(
            postId: postId,
            reply: reply,
            authorDisplayName: resolveAuthorName(reply),
            onOpenProfile: onOpenProfile,
            onReplyToThis: () => onReply(reply.id),
          ),
          if (children.isNotEmpty) const SizedBox(height: 14),
          for (final c in children)
            _ReplyBranch(
              reply: c,
              grouped: grouped,
              postId: postId,
              depth: depth + 1,
              onOpenProfile: onOpenProfile,
              onReply: onReply,
              resolveAuthorName: resolveAuthorName,
            ),
        ],
      ),
    );
  }
}

/// The ruled stats row under the post body (AppPostDetail "3 offers · 14
/// props · 2 replies"); here it carries the post's like toggle and count.
class _PostLikeRow extends StatelessWidget {
  const _PostLikeRow({required this.postId});

  final String postId;

  @override
  Widget build(BuildContext context) {
    final repo = FeedPostsRepository();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: Ex.rule),
          bottom: BorderSide(color: Ex.rule),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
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
                  return InkWell(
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
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            liked ? Icons.favorite : Icons.favorite_border,
                            size: 16,
                            color: liked ? Ex.red : Ex.muted,
                            fill: liked ? 1.0 : 0.0,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$n',
                            style: _PD.stat.copyWith(color: Colors.white),
                          ),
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
    );
  }
}

/// Initials disc for a reply author (AppPostDetail: 32px, pink / gold / teal
/// fill, black 13/600 initials).
class _ReplyInitials extends StatelessWidget {
  const _ReplyInitials({required this.name, required this.seed});

  final String name;
  final String seed;

  static const _fills = [Ex.pink, Ex.gold, Ex.teal];

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((e) => e.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length >= 2) return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    final p = parts.first;
    return (p.length >= 2 ? p.substring(0, 2) : p).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final fill = _fills[seed.codeUnits.fold<int>(0, (a, b) => a + b) % _fills.length];
    return Container(
      width: 32,
      height: 32,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: Text(
        _initials(name),
        style: const TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.black,
        ),
      ),
    );
  }
}

class _ReplyTile extends StatelessWidget {
  const _ReplyTile({
    required this.postId,
    required this.reply,
    required this.authorDisplayName,
    required this.onOpenProfile,
    required this.onReplyToThis,
  });

  final String postId;
  final FeedPostReply reply;
  final String authorDisplayName;
  final void Function(String uid) onOpenProfile;
  final VoidCallback onReplyToThis;

  @override
  Widget build(BuildContext context) {
    final repo = FeedPostsRepository();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final openProfile = reply.authorId.isEmpty ? null : () => onOpenProfile(reply.authorId);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: openProfile,
          child: _ReplyInitials(
            name: authorDisplayName,
            seed: reply.authorId.isEmpty ? reply.id : reply.authorId,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: openProfile,
                child: Text.rich(
                  TextSpan(
                    text: authorDisplayName,
                    style: _PD.replyName,
                    children: [
                      TextSpan(
                        text: ' · ${formatRelativeTime(reply.createdAt)}',
                        style: const TextStyle(fontWeight: FontWeight.w500, color: Ex.muted),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(reply.body, style: _PD.replyBody),
              const SizedBox(height: 2),
              Row(
                children: [
                  TextButton(
                    onPressed: onReplyToThis,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: Ex.muted,
                      textStyle: _PD.action,
                    ),
                    child: const Text('Reply'),
                  ),
                  const SizedBox(width: 14),
                  StreamBuilder<bool>(
                    stream: repo.watchReplyLikedByMe(postId, reply.id),
                    builder: (context, likedSnap) {
                      final liked = likedSnap.data ?? false;
                      return StreamBuilder<int>(
                        stream: repo.watchReplyLikeCount(postId, reply.id),
                        builder: (context, countSnap) {
                          final n = countSnap.data ?? 0;
                          return InkWell(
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
                                  Icon(
                                    liked ? Icons.favorite : Icons.favorite_border,
                                    size: 14,
                                    color: liked ? Ex.red : Ex.muted,
                                    fill: liked ? 1.0 : 0.0,
                                  ),
                                  const SizedBox(width: 4),
                                  Text('$n', style: _PD.action),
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
        ),
      ],
    );
  }
}
