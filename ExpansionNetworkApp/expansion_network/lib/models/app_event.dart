import 'package:cloud_firestore/cloud_firestore.dart';

/// Where an in-app event is in its run, set by admins from the portal (and
/// by the breakout callables for `breakouts`).
enum AppEventPhase {
  waiting,
  live,
  breakouts,
  ended;

  static AppEventPhase parse(Object? v) => switch (v) {
        'live' => AppEventPhase.live,
        'breakouts' => AppEventPhase.breakouts,
        'ended' => AppEventPhase.ended,
        _ => AppEventPhase.waiting,
      };
}

/// `app_events/{eventId}` — a livestream with chat and speed-networking
/// breakouts (see functions/src/callables/appEvents.ts for the model).
class AppEvent {
  const AppEvent({
    required this.id,
    required this.title,
    required this.description,
    required this.opensAt,
    required this.status,
    required this.phase,
    this.youtubeUrl,
    this.youtubeVideoId,
    this.breakoutRound = 0,
    this.breakoutMinutes,
    this.breakoutEndsAt,
  });

  final String id;
  final String title;
  final String description;
  final DateTime? opensAt;

  /// 'draft' | 'published'.
  final String status;
  final AppEventPhase phase;
  final String? youtubeUrl;
  final String? youtubeVideoId;
  final int breakoutRound;
  final int? breakoutMinutes;
  final DateTime? breakoutEndsAt;

  bool get isPublished => status == 'published';

  /// Members can enter (chat, presence, rooms) once a published event's
  /// `opens_at` has passed — the same test the Firestore rules apply.
  bool isOpen(DateTime now) => isPublished && opensAt != null && !now.isBefore(opensAt!);

  static AppEvent fromDoc(String id, Map<String, dynamic> d) {
    final title = _s(d['title']) ?? '';
    return AppEvent(
      id: id,
      title: title.isNotEmpty ? title : 'In-app event',
      description: _s(d['description']) ?? '',
      opensAt: appEventTs(d['opens_at']),
      status: _s(d['status']) ?? 'draft',
      phase: AppEventPhase.parse(d['phase']),
      youtubeUrl: _nonEmpty(d['youtube_url']),
      youtubeVideoId: _nonEmpty(d['youtube_video_id']),
      breakoutRound: d['breakout_round'] is num ? (d['breakout_round'] as num).toInt() : 0,
      breakoutMinutes: d['breakout_minutes'] is num ? (d['breakout_minutes'] as num).toInt() : null,
      breakoutEndsAt: appEventTs(d['breakout_ends_at']),
    );
  }
}

/// `app_events/{eventId}/rooms/{roomId}` — one breakout pair (or trio) for a
/// round. Written only by Cloud Functions.
class AppEventRoom {
  const AppEventRoom({
    required this.id,
    required this.round,
    required this.participantIds,
    required this.participants,
    required this.why,
    required this.status,
    this.endsAt,
    this.continueUids = const [],
    this.dmThreadIds = const [],
  });

  final String id;
  final int round;
  final List<String> participantIds;

  /// uid → (name, photo_url).
  final Map<String, ({String name, String? photoUrl})> participants;

  /// viewerUid → partnerUid → reason lines.
  final Map<String, Map<String, List<String>>> why;

  /// 'open' | 'closed'.
  final String status;
  final DateTime? endsAt;
  final List<String> continueUids;
  final List<String> dmThreadIds;

  bool get isOpen => status == 'open';

  List<String> partnersOf(String uid) => participantIds.where((p) => p != uid).toList();

  String nameOf(String uid) => participants[uid]?.name ?? 'Member';
  String? photoOf(String uid) => participants[uid]?.photoUrl;

  List<String> whyFor(String viewer, String partner) => why[viewer]?[partner] ?? const [];

  static AppEventRoom fromDoc(String id, Map<String, dynamic> d) {
    final people = <String, ({String name, String? photoUrl})>{};
    final rawPeople = d['participants'];
    if (rawPeople is Map) {
      rawPeople.forEach((k, v) {
        if (k is! String) return;
        final name = v is Map ? _s(v['name']) : null;
        final photo = v is Map ? _nonEmpty(v['photo_url']) : null;
        people[k] = (name: (name == null || name.isEmpty) ? 'Member' : name, photoUrl: photo);
      });
    }
    final why = <String, Map<String, List<String>>>{};
    final rawWhy = d['why'];
    if (rawWhy is Map) {
      rawWhy.forEach((viewer, byPartner) {
        if (viewer is! String || byPartner is! Map) return;
        final inner = <String, List<String>>{};
        byPartner.forEach((partner, lines) {
          if (partner is String && lines is List) inner[partner] = lines.whereType<String>().toList();
        });
        why[viewer] = inner;
      });
    }
    return AppEventRoom(
      id: id,
      round: d['round'] is num ? (d['round'] as num).toInt() : 0,
      participantIds: _strings(d['participant_ids']),
      participants: people,
      why: why,
      status: _s(d['status']) ?? 'closed',
      endsAt: appEventTs(d['ends_at']),
      continueUids: _strings(d['continue_uids']),
      dmThreadIds: _strings(d['dm_thread_ids']),
    );
  }
}

/// A livestream chat message (`app_events/{id}/messages`) or a breakout
/// message (`rooms/{roomId}/messages`, which carries no author fields).
class AppEventMessage {
  const AppEventMessage({
    required this.id,
    required this.senderId,
    required this.text,
    this.authorName,
    this.authorPhoto,
    this.createdAt,
  });

  final String id;
  final String senderId;
  final String text;
  final String? authorName;
  final String? authorPhoto;
  final DateTime? createdAt;

  static AppEventMessage? fromDoc(String id, Map<String, dynamic> d) {
    final sender = d['sender_id'];
    final text = d['text'];
    if (sender is! String || text is! String) return null;
    return AppEventMessage(
      id: id,
      senderId: sender,
      text: text,
      authorName: _nonEmpty(d['author_name']),
      authorPhoto: _nonEmpty(d['author_photo']),
      createdAt: appEventTs(d['created_at']),
    );
  }
}

DateTime? appEventTs(Object? v) {
  if (v is Timestamp) return v.toDate();
  if (v is DateTime) return v;
  return null;
}

String? _s(Object? v) => v is String ? v.trim() : null;

String? _nonEmpty(Object? v) {
  final s = _s(v);
  return (s == null || s.isEmpty) ? null : s;
}

List<String> _strings(Object? v) => v is List ? v.whereType<String>().toList() : const [];
