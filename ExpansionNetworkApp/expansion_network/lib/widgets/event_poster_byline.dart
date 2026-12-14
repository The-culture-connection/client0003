import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../profile/profile_utils.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import 'user_profile_modal.dart';

/// The event's poster as the redesign's Hosts `.chip`: avatar, name,
/// "Organizer", and a ghost **Message** pill for other members. Tapping the
/// chip opens [showUserProfileModal] for [userId].
class EventPosterByline extends StatelessWidget {
  const EventPosterByline({
    super.key,
    required this.userId,
    this.dense = false,
  });

  final String userId;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    if (userId.isEmpty) return const SizedBox.shrink();
    final me = FirebaseAuth.instance.currentUser?.uid;
    final repo = UserProfileRepository();

    return Semantics(
      label: 'Posted by',
      child: XrChip(
        onTap: () => showUserProfileModal(context, userId: userId),
        child: FutureBuilder<Map<String, dynamic>?>(
          future: repo.getUserDoc(userId),
          builder: (context, snap) {
            final d = snap.data;
            final name = d != null
                ? profileDisplayName(d)
                : (snap.connectionState == ConnectionState.waiting ? '…' : 'Member');
            final photoUrl = d != null ? profileString(d['photo_url']) : null;
            return EventHostChipRow(
              avatar: XrAvatar(photoUrl: photoUrl, name: name, seed: userId, size: XrAvatarSize.sm),
              name: name,
              action: (me != null && userId != me)
                  ? XrPill(
                      label: 'Message',
                      kind: XrPillKind.ghost,
                      small: true,
                      onPressed: () => context.push('/messages/direct/$userId'),
                    )
                  : null,
            );
          },
        ),
      ),
    );
  }
}

/// Contents of the Hosts `.chip row`: avatar, name over "Organizer", action.
class EventHostChipRow extends StatelessWidget {
  const EventHostChipRow({super.key, required this.avatar, required this.name, this.action});
  final Widget avatar;
  final String name;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        avatar,
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white),
              ),
              const Text('Organizer', style: Xr.captionPlain),
            ],
          ),
        ),
        if (action != null) ...[const SizedBox(width: 10), action!],
      ],
    );
  }
}
