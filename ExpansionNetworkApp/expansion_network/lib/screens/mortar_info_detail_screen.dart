import 'dart:async';

import 'package:flutter/material.dart';

import '../analytics/expansion_analytics.dart';
import '../models/mortar_info_post.dart';
import '../services/mortar_info_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/mortar_info_feed_tile.dart';

class MortarInfoDetailScreen extends StatefulWidget {
  const MortarInfoDetailScreen({super.key, required this.postId});

  final String postId;

  @override
  State<MortarInfoDetailScreen> createState() => _MortarInfoDetailScreenState();
}

class _MortarInfoDetailScreenState extends State<MortarInfoDetailScreen> {
  late final Future<MortarInfoPost?> _future = MortarInfoRepository().getPost(widget.postId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ExpansionAnalytics.log(
          'mortar_info_detail_started',
          entityId: widget.postId,
          sourceScreen: 'mortar_info_detail',
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return XrPage(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const XrBackBar(title: 'MORTAR'),
            FutureBuilder<MortarInfoPost?>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const XrLoading();
                }
                final post = snap.data;
                if (post == null) {
                  return const XrEmpty('This post is unavailable or was removed.');
                }
                return MortarInfoFeedTile(post: post, compact: false);
              },
            ),
          ],
        ),
      ),
    );
  }
}
