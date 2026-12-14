import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/feed_post.dart';
import '../services/feed_posts_repository.dart';
import '../theme/expansion_redesign.dart';
import '../utils/content_action_guard.dart';
import '../widgets/feed_post_card.dart';

/// Full community post feed (`feed_posts`), separate from the Events tab.
/// Pushed screen: [XrPage] + [XrBackBar] over a list of `.w-post` cards.
class SocialFeedScreen extends StatefulWidget {
  const SocialFeedScreen({super.key});

  @override
  State<SocialFeedScreen> createState() => _SocialFeedScreenState();
}

class _SocialFeedScreenState extends State<SocialFeedScreen> {
  final _repo = FeedPostsRepository();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('social_feed_started', sourceScreen: 'social_feed'));
    });
  }

  Future<void> _create() async {
    if (await blockContentActionIfSuspended(context, blockedSurfaceEvent: 'feed_post_create_blocked_suspended')) {
      return;
    }
    if (mounted) unawaited(context.push('/feed/post/create'));
  }

  @override
  Widget build(BuildContext context) {
    return XrPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
            child: XrBackBar(
              title: 'Posts',
              onBack: () => context.canPop() ? context.pop() : context.go('/home'),
              trailing: XrIconButton(icon: 'plus', tooltip: 'New post', onTap: _create),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<FeedPost>>(
              stream: _repo.watchPosts(limit: 100),
              builder: (context, snap) {
                if (snap.hasError) {
                  return ListView(
                    padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
                    children: [XrEmpty('Could not load posts.\n${snap.error}')],
                  );
                }
                if (!snap.hasData) return const XrLoading();
                final posts = snap.data!;
                if (posts.isEmpty) {
                  return ListView(
                    padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
                    children: [
                      XrEmpty(
                        'No posts yet. Share the first update.',
                        action: XrPill(label: 'New post', small: true, onPressed: _create),
                      ),
                    ],
                  );
                }
                return ListView.separated(
                  padding: EdgeInsets.fromLTRB(Xr.gutter, 0, Xr.gutter, 40 + MediaQuery.paddingOf(context).bottom),
                  itemCount: posts.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, i) {
                    final p = posts[i];
                    return FeedPostCard(
                      post: p,
                      onOpenPost: () {
                        unawaited(
                          ExpansionAnalytics.log(
                            'social_feed_post_opened',
                            entityId: p.id,
                            sourceScreen: 'social_feed',
                          ),
                        );
                        context.push('/feed/post/${p.id}');
                      },
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
