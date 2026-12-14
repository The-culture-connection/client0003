import 'dart:async';

import 'package:flutter/material.dart';

import '../../analytics/expansion_analytics.dart';
import '../../models/group_thread_firestore.dart';
import '../../services/group_thread_repository.dart';
import '../../theme/expansion_redesign.dart';
import '../user_profile_modal.dart';
import 'group_comment_tree.dart';

/// How this tile is shown: compact card in the group feed, or full thread inside a sheet.
enum GroupThreadTileVariant {
  /// `.chip` card; tap body/footer to open full thread. Author opens profile.
  listPreview,

  /// Full post body + comments (e.g. bottom sheet).
  fullDetail,
}

/// Opens a draggable sheet with the full thread (body + comments + voting).
Future<void> showGroupThreadDetailSheet(
  BuildContext context, {
  required String groupId,
  required FsGroupThread thread,
  required GroupThreadRepository repo,
}) {
  unawaited(
    ExpansionAnalytics.log(
      'group_thread_opened',
      entityId: thread.id,
      sourceScreen: 'group_thread',
      extra: <String, Object?>{'group_id': groupId},
    ),
  );
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C000000),
    builder: (ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.92,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          // The modal itself is transparent so this surface tracks the
          // draggable sheet's bounds; it has to be opaque or the group's
          // thread list reads straight through the open thread.
          // `.sheet` surface: 30px top radius, dark-red gradient, top border.
          return Container(
            clipBehavior: Clip.antiAlias,
            decoration: const BoxDecoration(
              borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF280E12), Color(0xFF0C0608)],
              ),
              border: Border(top: BorderSide(color: Color(0x33FFFFFF))),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  Container(
                    width: 44,
                    height: 5,
                    margin: const EdgeInsets.only(top: 10, bottom: 10),
                    decoration: BoxDecoration(color: const Color(0x59FFFFFF), borderRadius: BorderRadius.circular(3)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            thread.title?.trim().isNotEmpty == true ? thread.title! : 'Thread',
                            style: Xr.backTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 10),
                        XrIconButton(icon: 'x', tooltip: 'Close', onTap: () => Navigator.pop(ctx)),
                      ],
                    ),
                  ),
                  const XrHair(margin: EdgeInsets.only(top: 12)),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: EdgeInsets.only(bottom: 24 + MediaQuery.viewInsetsOf(context).bottom),
                      children: [
                        FirestoreThreadTile(
                          variant: GroupThreadTileVariant.fullDetail,
                          groupId: groupId,
                          thread: thread,
                          repo: repo,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

class FirestoreThreadTile extends StatefulWidget {
  const FirestoreThreadTile({
    super.key,
    required this.groupId,
    required this.thread,
    required this.repo,
    this.variant = GroupThreadTileVariant.listPreview,
  });

  final String groupId;
  final FsGroupThread thread;
  final GroupThreadRepository repo;
  final GroupThreadTileVariant variant;

  @override
  State<FirestoreThreadTile> createState() => _FirestoreThreadTileState();
}

class _FirestoreThreadTileState extends State<FirestoreThreadTile> {
  final _replyDraft = TextEditingController();
  ({String threadId, String? commentId})? _replyTarget;

  /// Downvote colour.
  static const _destructive = Xr.accentText;

  bool get _fullDetail => widget.variant == GroupThreadTileVariant.fullDetail;

  @override
  void didUpdateWidget(covariant FirestoreThreadTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thread.id != widget.thread.id) {
      _replyTarget = null;
      _replyDraft.clear();
    }
  }

  @override
  void dispose() {
    _replyDraft.dispose();
    super.dispose();
  }

  void _openFullThread() {
    showGroupThreadDetailSheet(context, groupId: widget.groupId, thread: widget.thread, repo: widget.repo);
  }

  Future<void> _vote(int direction) async {
    try {
      await widget.repo.setThreadVote(widget.groupId, widget.thread.id, direction);
      unawaited(
        ExpansionAnalytics.log(
          direction >= 0 ? 'group_thread_upvoted' : 'group_thread_downvoted',
          entityId: widget.thread.id,
          sourceScreen: 'group_thread',
          extra: <String, Object?>{'group_id': widget.groupId},
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _voteComment(String commentId, int direction) async {
    try {
      await widget.repo.setCommentVote(widget.groupId, widget.thread.id, commentId, direction);
      unawaited(
        ExpansionAnalytics.log(
          direction >= 0 ? 'group_comment_upvoted' : 'group_comment_downvoted',
          entityId: widget.thread.id,
          sourceScreen: 'group_thread',
          extra: <String, Object?>{'group_id': widget.groupId, 'comment_id': commentId},
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _submitComment({String? parentId}) async {
    final text = _replyDraft.text.trim();
    if (text.isEmpty) return;
    try {
      await widget.repo.createComment(
        groupId: widget.groupId,
        threadId: widget.thread.id,
        body: text,
        parentCommentId: parentId,
      );
      await ExpansionAnalytics.log(
        'group_thread_comment_submitted',
        entityId: widget.thread.id,
        sourceScreen: 'group_thread',
        extra: <String, Object?>{'group_id': widget.groupId},
      );
      if (mounted) {
        setState(() {
          _replyDraft.clear();
          _replyTarget = null;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thread;
    final previewClamp = !_fullDetail;

    Widget voteBlock() {
      return StreamBuilder<int>(
        stream: widget.repo.watchThreadScore(widget.groupId, t.id),
        initialData: 0,
        builder: (context, snap) {
          final score = snap.data ?? 0;
          return StreamBuilder<int?>(
            stream: widget.repo.watchMyThreadVote(widget.groupId, t.id),
            builder: (context, voteSnap) {
              return GroupVoteRow(
                score: score,
                userVote: voteSnap.data,
                onUp: () => _vote(1),
                onDown: () => _vote(-1),
                destructive: _destructive,
              );
            },
          );
        },
      );
    }

    // Author row: `.av.sm` + 13/500 name + caption time (· role).
    Widget authorRow() {
      final role = (t.authorRole ?? '').trim();
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: t.authorId.isEmpty ? null : () => showUserProfileModal(context, userId: t.authorId),
        child: Row(
          children: [
            XrAvatar(name: t.authorName, seed: t.authorId.isEmpty ? t.authorName : t.authorId, size: XrAvatarSize.sm),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.authorName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
                  ),
                  Text(
                    role.isEmpty ? t.timeLabel : '${t.timeLabel} · $role',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Xr.captionPlain,
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    Widget titleAndBody() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.title != null && t.title!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(t.title!, style: Xr.wTitle),
          ],
          SizedBox(height: t.title != null && t.title!.isNotEmpty ? 4 : 10),
          Text(
            t.body,
            style: Xr.bodyText.copyWith(color: Colors.white),
            maxLines: previewClamp ? 3 : null,
            overflow: previewClamp ? TextOverflow.ellipsis : null,
          ),
        ],
      );
    }

    // `.caption` with the msg icon: real comment count, then the vote row.
    Widget footerRow() {
      return Row(
        children: [
          StreamBuilder<List<FsGroupComment>>(
            stream: widget.repo.watchComments(widget.groupId, t.id),
            builder: (context, cs) {
              final n = cs.data?.length ?? 0;
              return Row(
                children: [
                  const XrIcon('msg', size: 12, color: Xr.faint),
                  const SizedBox(width: 5),
                  Text('$n ${n == 1 ? 'comment' : 'comments'}', style: Xr.captionPlain),
                ],
              );
            },
          ),
          const Spacer(),
          voteBlock(),
        ],
      );
    }

    final contentColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        authorRow(),
        titleAndBody(),
        const SizedBox(height: 8),
        footerRow(),
        if (_fullDetail) ...[
          const XrHair(margin: EdgeInsets.only(top: 8, bottom: 12)),
          _replyComposer(
            hint: 'Write a comment…',
            show: _replyTarget?.threadId == t.id && _replyTarget?.commentId == null,
            onSubmit: () => _submitComment(parentId: null),
          ),
          if (_replyTarget?.threadId != t.id || _replyTarget?.commentId != null)
            Align(
              alignment: Alignment.centerLeft,
              child: XrPill(
                label: 'Add a comment',
                icon: 'msg',
                kind: XrPillKind.ghost,
                small: true,
                onPressed: () => setState(() {
                  _replyTarget = (threadId: t.id, commentId: null);
                  _replyDraft.clear();
                }),
              ),
            ),
          const SizedBox(height: 12),
          StreamBuilder<List<FsGroupComment>>(
            stream: widget.repo.watchComments(widget.groupId, t.id),
            builder: (context, snap) {
              final list = snap.data ?? [];
              if (list.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('No comments yet. Be the first to comment!', style: Xr.caption),
                );
              }
              final roots = list.where((c) => c.parentCommentId == null || c.parentCommentId!.isEmpty).toList();
              return Column(
                children: roots
                    .map(
                      (c) => GroupCommentTree(
                        comment: c,
                        all: list,
                        groupId: widget.groupId,
                        threadId: t.id,
                        repo: widget.repo,
                        depth: 0,
                        replyTarget: _replyTarget,
                        replyDraft: _replyDraft,
                        onReply: (cid) => setState(() {
                          _replyTarget = (threadId: t.id, commentId: cid);
                          _replyDraft.clear();
                        }),
                        onCancelReply: () => setState(() => _replyTarget = null),
                        onSubmitReply: (parentId) => _submitComment(parentId: parentId),
                        onVote: _voteComment,
                        destructive: _destructive,
                      ),
                    )
                    .toList(),
              );
            },
          ),
        ],
      ],
    );

    if (_fullDetail) {
      return Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 8), child: contentColumn);
    }

    return XrChip(onTap: _openFullThread, child: contentColumn);
  }

  Widget _replyComposer({required String hint, required bool show, required VoidCallback onSubmit}) {
    if (!show) return const SizedBox.shrink();
    return GroupReplyField(
      controller: _replyDraft,
      hint: hint,
      onSubmit: onSubmit,
      onCancel: () => setState(() => _replyTarget = null),
    );
  }
}
