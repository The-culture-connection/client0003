import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../models/group_thread_firestore.dart';
import '../../services/group_thread_repository.dart';
import '../../theme/expansion_redesign.dart';

class GroupCommentTree extends StatelessWidget {
  const GroupCommentTree({
    super.key,
    required this.comment,
    required this.all,
    required this.groupId,
    required this.threadId,
    required this.repo,
    required this.depth,
    required this.replyTarget,
    required this.replyDraft,
    required this.onReply,
    required this.onCancelReply,
    required this.onSubmitReply,
    required this.onVote,
    required this.destructive,
  });

  final FsGroupComment comment;
  final List<FsGroupComment> all;
  final String groupId;
  final String threadId;
  final GroupThreadRepository repo;
  final int depth;
  final ({String threadId, String? commentId})? replyTarget;
  final TextEditingController replyDraft;
  final void Function(String commentId) onReply;
  final VoidCallback onCancelReply;
  final void Function(String parentId) onSubmitReply;
  final void Function(String commentId, int direction) onVote;
  final Color destructive;

  List<FsGroupComment> get _children => all.where((c) => c.parentCommentId == comment.id).toList();

  @override
  Widget build(BuildContext context) {
    final replyingHere = replyTarget?.threadId == threadId && replyTarget?.commentId == comment.id;
    final uid = FirebaseAuth.instance.currentUser?.uid;

    final indent = depth.clamp(0, 8) * 6.0;
    return Container(
      margin: EdgeInsets.only(left: indent, top: 4),
      decoration: depth > 0 ? const BoxDecoration(border: Border(left: BorderSide(color: Xr.hair, width: 2))) : null,
      padding: EdgeInsets.only(left: depth > 0 ? 10 : 0, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              XrAvatar(
                name: comment.authorName,
                seed: comment.authorId.isEmpty ? comment.authorName : comment.authorId,
                size: XrAvatarSize.xs,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: comment.authorName,
                        style: const TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                      ),
                      TextSpan(text: '  ${comment.timeLabel}', style: Xr.captionPlain),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(comment.body, style: Xr.bodyText.copyWith(color: Xr.strong)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    // Sum votes live from `comments/{id}/votes` (same as thread header). Avoid `comment.score`
                    // on the doc alone — that denormalized field can lag behind subcollection writes.
                    StreamBuilder<int>(
                      stream: repo.watchCommentScore(groupId, threadId, comment.id),
                      initialData: comment.score,
                      builder: (context, scoreSnap) {
                        final score = scoreSnap.data ?? comment.score;
                        return StreamBuilder<int?>(
                          stream: repo.watchMyCommentVote(groupId, threadId, comment.id),
                          builder: (context, vs) => GroupVoteRow(
                            score: score,
                            userVote: vs.data,
                            small: true,
                            destructive: destructive,
                            onUp: () => onVote(comment.id, 1),
                            onDown: () => onVote(comment.id, -1),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 10),
                    TextButton.icon(
                      onPressed: uid == null ? null : () => onReply(comment.id),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: Xr.muted,
                      ),
                      icon: const XrIcon('reply', size: 12, color: Xr.muted),
                      label: const Text('Reply', style: TextStyle(fontFamily: Xr.font, fontSize: 11)),
                    ),
                  ],
                ),
                if (replyingHere)
                  GroupReplyField(
                    controller: replyDraft,
                    hint: 'Write a reply…',
                    onSubmit: () => onSubmitReply(comment.id),
                    onCancel: onCancelReply,
                  ),
              ],
            ),
          ),
          ..._children.map(
            (c) => GroupCommentTree(
              comment: c,
              all: all,
              groupId: groupId,
              threadId: threadId,
              repo: repo,
              depth: depth + 1,
              replyTarget: replyTarget,
              replyDraft: replyDraft,
              onReply: onReply,
              onCancelReply: onCancelReply,
              onSubmitReply: onSubmitReply,
              onVote: onVote,
              destructive: destructive,
            ),
          ),
        ],
      ),
    );
  }
}

/// Inline vote control: up chevron, live score, down chevron. Disabled when
/// signed out.
class GroupVoteRow extends StatelessWidget {
  const GroupVoteRow({
    super.key,
    required this.score,
    required this.userVote,
    required this.onUp,
    required this.onDown,
    required this.destructive,
    this.small = false,
  });

  final int score;
  final int? userVote;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final Color destructive;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final disabled = FirebaseAuth.instance.currentUser?.uid == null;
    final iconSize = small ? 14.0 : 16.0;
    Widget btn({required bool up, required bool on, required Color onColor, required VoidCallback cb}) {
      final icon = XrIcon('chevd', size: iconSize, stroke: 2, color: on ? onColor : Xr.muted);
      return Semantics(
        button: true,
        label: up ? 'Upvote' : 'Downvote',
        child: InkResponse(
          radius: 16,
          onTap: disabled ? null : cb,
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: up ? RotatedBox(quarterTurns: 2, child: icon) : icon,
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        btn(up: true, on: userVote == 1, onColor: Colors.white, cb: onUp),
        Text(
          '$score',
          style: TextStyle(
            fontFamily: Xr.font,
            fontSize: small ? 11 : 12,
            fontWeight: FontWeight.w600,
            color: userVote == 1
                ? Colors.white
                : userVote == -1
                    ? destructive
                    : Xr.strong,
          ),
        ),
        btn(up: false, on: userVote == -1, onColor: destructive, cb: onDown),
      ],
    );
  }
}

/// Comment / reply input: `.field2` pill + round accent send, with Cancel.
class GroupReplyField extends StatelessWidget {
  const GroupReplyField({super.key, required this.controller, required this.hint, required this.onSubmit, required this.onCancel});

  final TextEditingController controller;
  final String hint;
  final VoidCallback onSubmit;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: XrComposerField(controller: controller, hint: hint, onSubmitted: (_) => onSubmit()),
            ),
            const SizedBox(width: 10),
            XrIconButton(icon: 'send', tooltip: 'Send', size: 42, round: true, filled: Xr.accent, onTap: onSubmit),
          ],
        ),
        TextButton(
          onPressed: onCancel,
          style: TextButton.styleFrom(foregroundColor: Xr.muted, padding: const EdgeInsets.symmetric(horizontal: 4)),
          child: const Text('Cancel', style: TextStyle(fontFamily: Xr.font, fontSize: 11.5)),
        ),
      ],
    );
  }
}
