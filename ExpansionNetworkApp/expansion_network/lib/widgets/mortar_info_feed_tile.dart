import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../analytics/expansion_analytics.dart';
import '../models/mortar_info_post.dart';
import '../theme/expansion_redesign.dart';
import '../utils/safe_launch_url.dart';

String mortarInfoRelativeTime(DateTime? at) {
  if (at == null) return 'Recently';
  final diff = DateTime.now().difference(at);
  if (diff.inSeconds < 45) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m';
  if (diff.inHours < 24) return '${diff.inHours}h';
  if (diff.inDays < 7) return '${diff.inDays}d';
  if (diff.inDays < 365) return '${(diff.inDays / 7).floor()}w';
  return '${(diff.inDays / 365).floor()}y';
}

String? _linkHost(String? url) {
  if (url == null || url.trim().isEmpty) return null;
  return Uri.tryParse(url.trim())?.host;
}

/// A MORTAR HQ announcement in the Expansion redesign kit — a `.panel` with
/// the MORTAR byline, title, body, newsletter link and media (MORTAR feed row
/// or full detail).
class MortarInfoFeedTile extends StatelessWidget {
  const MortarInfoFeedTile({
    super.key,
    required this.post,
    this.compact = false,
    this.onOpenDetail,
  });

  final MortarInfoPost post;
  final bool compact;
  final VoidCallback? onOpenDetail;

  @override
  Widget build(BuildContext context) {
    return XrPanel(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      onTap: onOpenDetail,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const XrAvatar(name: 'MORTAR', seed: 'mortar', size: XrAvatarSize.sm),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('MORTAR', style: Xr.listTitle),
                    SizedBox(height: 2),
                    Text(
                      'Alumni Network · Official update',
                      style: Xr.listSub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(mortarInfoRelativeTime(post.createdAt), style: Xr.caption),
            ],
          ),
          const SizedBox(height: 14),
          if (post.title.trim().isNotEmpty) ...[
            Text(
              post.title.trim(),
              style: compact ? Xr.wTitle : Xr.h2.copyWith(fontSize: 18),
            ),
            const SizedBox(height: 6),
          ],
          if (post.body.trim().isNotEmpty)
            Text(
              post.body.trim(),
              maxLines: compact ? 4 : null,
              overflow: compact ? TextOverflow.ellipsis : TextOverflow.visible,
              style: Xr.bodyText,
            ),
          if (post.hasNewsletterLink) ...[
            const SizedBox(height: 12),
            _NewsletterLinkCard(
              postId: post.id,
              url: post.newsletterUrl!.trim(),
              label: post.newsletterLabel,
            ),
          ],
          if (post.media.isNotEmpty) ...[
            const SizedBox(height: 12),
            _MediaStrip(media: post.media, compact: compact),
          ],
        ],
      ),
    );
  }
}

class _NewsletterLinkCard extends StatelessWidget {
  const _NewsletterLinkCard({
    required this.postId,
    required this.url,
    this.label,
  });

  final String postId;
  final String url;
  final String? label;

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await safeLaunchExternalUrl(
      uri,
      messengerContext: context,
      userFailureMessage: 'Could not open newsletter link',
    );
    if (ok && context.mounted) {
      await ExpansionAnalytics.log(
        'mortar_info_external_link_opened',
        entityId: postId,
        sourceScreen: 'mortar_info',
        extra: <String, Object?>{'link_host': _linkHost(url) ?? ''},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = _linkHost(url) ?? url;
    final title = (label != null && label!.trim().isNotEmpty) ? label!.trim() : 'Newsletter & resources';

    return XrChip(
      onTap: () => _open(context),
      child: Row(
        children: [
          const XrIcon('doc', color: Xr.accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Xr.strongSmall.copyWith(fontSize: 13),
                ),
                const SizedBox(height: 2),
                Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: Xr.listSub),
              ],
            ),
          ),
          const SizedBox(width: 10),
          const XrIcon('chev', size: 16, color: Xr.muted),
        ],
      ),
    );
  }
}

class _MediaStrip extends StatelessWidget {
  const _MediaStrip({required this.media, required this.compact});

  final List<MortarInfoMediaItem> media;
  final bool compact;

  static final _radius = BorderRadius.circular(Xr.rChip);

  static Widget _spinner() => const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: Xr.accent),
        ),
      );

  static Widget _broken() => const Center(child: XrIcon('image', size: 24, color: Xr.muted));

  @override
  Widget build(BuildContext context) {
    // Tall cap so portrait / logo art shows in full (contain), not cropped like cover.
    final singleMaxH = compact ? 420.0 : 640.0;
    final carouselH = compact ? 200.0 : 260.0;
    if (media.length == 1) {
      final m = media.first;
      return ClipRRect(
        borderRadius: _radius,
        child: ColoredBox(
          color: const Color(0x0DFFFFFF),
          child: SizedBox(
            width: double.infinity,
            height: singleMaxH,
            child: m.isVideo
                ? _MortarInlineVideo(url: m.url, height: singleMaxH)
                : CachedNetworkImage(
                    imageUrl: m.url,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    height: singleMaxH,
                    alignment: Alignment.center,
                    placeholder: (_, _) => _spinner(),
                    errorWidget: (_, _, _) => _broken(),
                  ),
          ),
        ),
      );
    }

    return SizedBox(
      height: carouselH,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: media.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final m = media[i];
          final w = compact ? 220.0 : 300.0;
          return ClipRRect(
            borderRadius: _radius,
            child: ColoredBox(
              color: const Color(0x0DFFFFFF),
              child: SizedBox(
                width: w,
                height: carouselH,
                child: m.isVideo
                    ? _MortarInlineVideo(url: m.url, height: carouselH)
                    : CachedNetworkImage(
                        imageUrl: m.url,
                        fit: BoxFit.contain,
                        width: w,
                        height: carouselH,
                        alignment: Alignment.center,
                        placeholder: (_, _) => _spinner(),
                        errorWidget: (_, _, _) => _broken(),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// In-app playback for Storage/network video so we do not rely on [url_launcher] (Android Pigeon).
class _MortarInlineVideo extends StatefulWidget {
  const _MortarInlineVideo({required this.url, required this.height});

  final String url;
  final double height;

  @override
  State<_MortarInlineVideo> createState() => _MortarInlineVideoState();
}

class _MortarInlineVideoState extends State<_MortarInlineVideo> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final uri = Uri.tryParse(widget.url);
    if (uri == null) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    final c = VideoPlayerController.networkUrl(uri);
    try {
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      await c.setLooping(false);
      await c.setVolume(1);
      c.addListener(_onVideoTick);
      setState(() => _controller = c);
    } catch (_) {
      await c.dispose();
      if (mounted) setState(() => _failed = true);
    }
  }

  void _onVideoTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller?.removeListener(_onVideoTick);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return ColoredBox(
        color: const Color(0x0DFFFFFF),
        child: Center(
          child: XrPill(
            label: 'Open video',
            kind: XrPillKind.ghost,
            small: true,
            onPressed: () {
              final u = Uri.tryParse(widget.url);
              if (u != null) {
                safeLaunchExternalUrl(u, messengerContext: context, userFailureMessage: 'Could not open video');
              }
            },
          ),
        ),
      );
    }

    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const ColoredBox(
        color: Color(0xFF101010),
        child: Center(
          child: SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2, color: Xr.accent),
          ),
        ),
      );
    }

    final showPlayOverlay = !c.value.isPlaying;

    return Material(
      color: Colors.black,
      child: InkWell(
        onTap: _togglePlay,
        child: Stack(
          fit: StackFit.expand,
          alignment: Alignment.center,
          children: [
            FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: c.value.size.width,
                height: c.value.size.height,
                child: VideoPlayer(c),
              ),
            ),
            if (showPlayOverlay)
              ColoredBox(
                color: Colors.black38,
                child: Center(
                  child: Icon(
                    Icons.play_circle_filled,
                    size: widget.height > 180 ? 56 : 44,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
