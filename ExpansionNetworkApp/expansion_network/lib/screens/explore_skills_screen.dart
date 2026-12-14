import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../models/explore_skill_listing.dart';
import '../services/explore_listings_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import '../widgets/user_profile_modal.dart';

/// Skills-only list (sub-page of Explore), as `.w-skill` cards on an [XrPage].
class ExploreSkillsScreen extends StatelessWidget {
  const ExploreSkillsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = ExploreListingsRepository();

    return XrPage(
      child: StreamBuilder<List<ExploreSkillListing>>(
        stream: repo.watchSkillListings(),
        builder: (context, snap) {
          final list = snap.data ?? [];
          final Widget body;
          if (snap.hasError) {
            body = XrEmpty('${snap.error}');
          } else if (list.isEmpty && snap.connectionState == ConnectionState.waiting) {
            body = const XrLoading();
          } else if (list.isEmpty) {
            body = const XrEmpty('No skill listings yet.');
          } else {
            body = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < list.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  _SkillCard(listing: list[i]),
                ],
              ],
            );
          }
          return ListView(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
            children: [
              XrBackBar(
                title: 'Skills',
                onBack: () => context.pop(),
                trailing: XrIconButton(
                  icon: 'plus',
                  tooltip: 'Offer a skill',
                  onTap: () => context.push('/explore/skills/create'),
                ),
              ),
              const Text('What members are offering', style: Xr.caption),
              const SizedBox(height: 16),
              body,
            ],
          );
        },
      ),
    );
  }
}

class _SkillCard extends StatelessWidget {
  const _SkillCard({required this.listing});

  final ExploreSkillListing listing;

  @override
  Widget build(BuildContext context) {
    final name = (listing.authorName ?? '').trim();
    final meta = [
      if (listing.industry != null && listing.industry!.isNotEmpty) listing.industry!,
      if (listing.location != null && listing.location!.isNotEmpty) listing.location!,
    ].join(' · ');
    final poster = [
      if (name.isNotEmpty) name,
      if (listing.createdAt != null) formatRelativeTime(listing.createdAt!),
    ].join(' · ');
    return XrTile(
      kind: XrTileKind.skill,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XrTileLabel(meta.isEmpty ? 'Skill' : 'Skill · $meta', icon: 'swap', color: Xr.tealText),
          Text(listing.title, style: Xr.wTitle),
          if (listing.skillsOffering.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Offers: ${listing.skillsOffering.join(' · ')}', style: Xr.wMeta),
            ),
          if (listing.summary != null && listing.summary!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(listing.summary!, maxLines: 3, overflow: TextOverflow.ellipsis, style: Xr.wMeta),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: listing.authorId.isEmpty ? null : () => showUserProfileModal(context, userId: listing.authorId),
                  child: Row(
                    children: [
                      XrAvatar(name: name.isEmpty ? '?' : name, seed: listing.authorId, size: XrAvatarSize.xs),
                      const SizedBox(width: 8),
                      Expanded(child: Text(poster, maxLines: 1, overflow: TextOverflow.ellipsis, style: Xr.wMeta)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              XrPill(
                label: 'Message',
                icon: 'msg',
                small: true,
                kind: XrPillKind.ghost,
                onPressed: listing.authorId.isEmpty
                    ? null
                    : () => context.push(
                          '/messages/direct/${listing.authorId}?attach=skill&id=${listing.id}',
                        ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
