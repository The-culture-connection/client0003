import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../models/community_event.dart';
import '../profile/profile_utils.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';

/// One event in the Events lists — the redesign's `VIEWS.events` `.list-row`:
/// date badge (with weekday), title, `time · place` line, and the
/// `.widgetrow` minis, shown only when there is real data for them
/// (registered count + attendee avatars, the event's own photo, the host).
class EventListRow extends StatelessWidget {
  const EventListRow({super.key, required this.event, required this.uid, required this.onTap, this.footer, this.last = false});

  final CommunityEvent event;
  final String? uid;
  final VoidCallback onTap;

  /// Extra content under the minis (e.g. the Register action on `/events`).
  final Widget? footer;
  final bool last;

  static String price(CommunityEvent e) => '\$${(e.resolvedTicketPriceCents / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final e = event;
    final registered = uid != null && e.isRegistered(uid!);
    final hasImage = (e.imageUrl ?? '').trim().isNotEmpty;

    final metaBits = <Widget>[
      if (e.time.trim().isNotEmpty) _meta('clock', e.time.trim()),
      if (e.location.trim().isNotEmpty) _meta('pin', e.location.trim()),
      if (e.resolvedTicketPriceCents > 0) _meta('ticket', price(e)),
    ];
    final minis = <Widget>[
      if (e.registeredCount > 0)
        XrMini(
          title: '${e.registeredCount} going',
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: EventGoingAvatars(userIds: e.registeredUsers, max: 3),
          ),
        ),
      if (hasImage) _ImageMini(url: e.imageUrl!.trim()),
      if (e.isMortarHostedEvent)
        const XrMini(title: 'Host', child: Text('MORTAR'))
      else if (e.showsMemberPoster)
        XrMini(title: 'Host', child: EventMemberName(userId: e.createdBy!)),
    ];

    return Semantics(
      button: true,
      child: XrListRow(
        alignTop: true,
        last: last,
        onTap: onTap,
        leading: EventDateBadge(date: e.date),
        title: e.title,
        titleWidget: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(e.title, style: Xr.listTitle, maxLines: 2, overflow: TextOverflow.ellipsis)),
            if (registered) ...[
              const SizedBox(width: 8),
              const XrTag('Registered', on: true, compact: true),
            ],
          ],
        ),
        subtitleWidget: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (metaBits.isNotEmpty)
              Wrap(
                spacing: 4,
                runSpacing: 2,
                children: [
                  for (var i = 0; i < metaBits.length; i++) ...[
                    if (i > 0) const Text('·', style: Xr.listSub),
                    metaBits[i],
                  ],
                ],
              ),
            if (minis.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < minis.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(child: minis[i]),
                      ],
                    ],
                  ),
                ),
              ),
            if (footer != null) Padding(padding: const EdgeInsets.only(top: 12), child: footer),
          ],
        ),
      ),
    );
  }

  static Widget _meta(String icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          XrIcon(icon, size: 11, color: Xr.muted),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: Xr.listSub, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      );
}

/// `.datebadge` with weekday; events with no date show "TBD" in the same
/// badge.
class EventDateBadge extends StatelessWidget {
  const EventDateBadge({super.key, required this.date});
  final DateTime? date;

  @override
  Widget build(BuildContext context) {
    final d = date;
    if (d != null) return XrDateBadge(date: d, showWeekday: true);
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(gradient: Xr.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: Xr.chipBorder)),
      alignment: Alignment.center,
      child: const Text('TBD', style: TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w600, color: Xr.accentText)),
    );
  }
}

/// `.mini` filled with the event's own photo (the mockup's gradient mini).
class _ImageMini extends StatelessWidget {
  const _ImageMini({required this.url});
  final String url;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 70),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0x0DFFFFFF),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0x33FFFFFF)),
        ),
        // The image is positioned so it never drives the row's intrinsic
        // height (a tall flyer would otherwise stretch every mini).
        child: Stack(
          children: [
            const SizedBox(height: 68, width: double.infinity),
            Positioned.fill(
              child: CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.cover,
                errorWidget: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      );
}

/// A member's display name, loaded from their profile.
class EventMemberName extends StatelessWidget {
  const EventMemberName({super.key, required this.userId, this.style});
  final String userId;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _EventUserCache.get(userId),
      builder: (context, snap) {
        final d = snap.data;
        final name = d != null ? profileDisplayName(d) : (snap.connectionState == ConnectionState.waiting ? '…' : 'Member');
        return Text(name, style: style, maxLines: 2, overflow: TextOverflow.ellipsis);
      },
    );
  }
}

/// `.avs` stack of the first [max] registered members' real avatars.
class EventGoingAvatars extends StatelessWidget {
  const EventGoingAvatars({super.key, required this.userIds, this.max = 5});
  final List<String> userIds;
  final int max;

  @override
  Widget build(BuildContext context) {
    final ids = userIds.where((id) => id.isNotEmpty).take(max).toList();
    if (ids.isEmpty) return const SizedBox.shrink();
    return FutureBuilder<List<Map<String, dynamic>?>>(
      future: Future.wait(ids.map(_EventUserCache.get)),
      builder: (context, snap) {
        final docs = snap.data;
        return XrAvatarStack(
          avatars: [
            for (var i = 0; i < ids.length; i++)
              (
                docs?[i] == null ? null : profileString(docs![i]!['photo_url']),
                docs?[i] == null ? '' : profileDisplayName(docs![i]!),
                ids[i],
              ),
          ],
        );
      },
    );
  }
}

/// Per-session memo of profile lookups so list rebuilds (the events stream
/// re-emits on every RSVP) don't refetch the same user docs.
abstract final class _EventUserCache {
  static final Map<String, Future<Map<String, dynamic>?>> _m = {};
  static final UserProfileRepository _repo = UserProfileRepository();

  static Future<Map<String, dynamic>?> get(String uid) {
    return _m.putIfAbsent(uid, () => _repo.getUserDoc(uid).catchError((Object _) {
          _m.remove(uid);
          return null;
        }));
  }
}

/// Lays [events] (already date-sorted) out as rows with the mockup's section
/// tags, computed from each event's real date: "Earlier" (before today),
/// "This month", "Coming up" (later months) and "Date TBD".
List<Widget> eventRowsWithSections(List<CommunityEvent> events, Widget Function(CommunityEvent e, bool last) row) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  String section(CommunityEvent e) {
    final d = e.date;
    if (d == null) return 'Date TBD';
    final day = DateTime(d.year, d.month, d.day);
    if (day.isBefore(today)) return 'Earlier';
    if (d.year == now.year && d.month == now.month) return 'This month';
    return 'Coming up';
  }

  final out = <Widget>[];
  String? current;
  for (var i = 0; i < events.length; i++) {
    final e = events[i];
    final s = section(e);
    if (s != current) {
      current = s;
      out.add(
        Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 10),
          child: Align(alignment: Alignment.centerLeft, child: _SectionTag(s, green: s == 'This month')),
        ),
      );
    }
    final last = i == events.length - 1 || section(events[i + 1]) != s;
    out.add(row(e, last));
  }
  return out;
}

/// `.tag` section marker; [green] is the mockup's "This month" colouring
/// (`#7be3a4`, border at .5).
class _SectionTag extends StatelessWidget {
  const _SectionTag(this.label, {this.green = false});
  final String label;
  final bool green;

  @override
  Widget build(BuildContext context) {
    if (!green) return XrTag(label);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 11),
      decoration: BoxDecoration(
        color: const Color(0x0AFFFFFF),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: const Color(0x807BE3A4)),
      ),
      child: Text(label, style: const TextStyle(fontFamily: Xr.font, fontSize: 11, color: Xr.green)),
    );
  }
}
