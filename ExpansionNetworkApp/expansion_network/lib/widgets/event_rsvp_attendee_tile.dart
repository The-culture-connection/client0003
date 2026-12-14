import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../profile/profile_utils.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import 'user_profile_modal.dart';

/// One RSVP row (`.list-row`): avatar + name, tappable for the profile
/// modal; a ghost **Message** pill for other members.
class EventRsvpAttendeeTile extends StatelessWidget {
  const EventRsvpAttendeeTile({
    super.key,
    required this.userId,
    this.dense = false,
    this.last = false,
  });

  final String userId;
  final bool dense;
  final bool last;

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) return const SizedBox.shrink();
    final me = FirebaseAuth.instance.currentUser?.uid;
    final repo = UserProfileRepository();

    return FutureBuilder<Map<String, dynamic>?>(
      future: repo.getUserDoc(userId),
      builder: (context, snap) {
        final d = snap.data;
        final name = d != null ? profileDisplayName(d) : (snap.connectionState == ConnectionState.waiting ? '…' : 'Member');
        final photoUrl = d != null ? profileString(d['photo_url']) : null;
        return XrListRow(
          last: last,
          onTap: () => showUserProfileModal(context, userId: userId),
          leading: XrAvatar(photoUrl: photoUrl, name: name, seed: userId, size: dense ? XrAvatarSize.sm : XrAvatarSize.md),
          title: name,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (me != null && userId != me)
                XrPill(
                  label: 'Message',
                  kind: XrPillKind.ghost,
                  small: true,
                  onPressed: () => context.push('/messages/direct/$userId'),
                ),
              const SizedBox(width: 6),
              const XrIcon('chev', size: 16, color: Xr.muted),
            ],
          ),
        );
      },
    );
  }
}
