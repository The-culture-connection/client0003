import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/mortar_info_post.dart';
import '../services/mortar_info_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/mortar_info_feed_tile.dart';

/// Full list of published Mortar announcements (`mortar_info_posts`).
class MortarFeedScreen extends StatefulWidget {
  const MortarFeedScreen({super.key});

  @override
  State<MortarFeedScreen> createState() => _MortarFeedScreenState();
}

class _MortarFeedScreenState extends State<MortarFeedScreen> {
  final _stream = MortarInfoRepository().watchPublishedPosts(limit: 100);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(ExpansionAnalytics.log('mortar_feed_started', sourceScreen: 'mortar_feed'));
    });
  }

  @override
  Widget build(BuildContext context) {
    return XrPage(
      child: StreamBuilder<List<MortarInfoPost>>(
        stream: _stream,
        builder: (context, snap) {
          final Widget? state;
          if (snap.hasError) {
            state = XrEmpty('Could not load posts.\n${snap.error}');
          } else if (!snap.hasData) {
            state = const XrLoading();
          } else if (snap.data!.isEmpty) {
            state = const XrEmpty('No MORTAR updates yet.');
          } else {
            state = null;
          }
          final posts = snap.data ?? const <MortarInfoPost>[];
          final count = state == null ? posts.length : 1;
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
            itemCount: count + 1,
            separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 0 : 12),
            itemBuilder: (context, i) {
              if (i == 0) return const XrBackBar(title: 'MORTAR feed');
              if (state != null) return state;
              final p = posts[i - 1];
              return MortarInfoFeedTile(
                post: p,
                compact: true,
                onOpenDetail: () {
                  unawaited(
                    ExpansionAnalytics.log(
                      'mortar_feed_item_opened',
                      entityId: p.id,
                      sourceScreen: 'mortar_feed',
                    ),
                  );
                  context.push('/mortar-info/${p.id}');
                },
              );
            },
          );
        },
      ),
    );
  }
}
