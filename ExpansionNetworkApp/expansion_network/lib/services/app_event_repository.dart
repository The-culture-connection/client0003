import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';

import '../models/app_event.dart';
import '../profile/profile_utils.dart';
import 'user_profile_repository.dart';

/// How fresh a presence heartbeat must be to count as "here" — matches
/// `PRESENCE_WINDOW_MS` in functions/src/callables/appEvents.ts.
const Duration kAppEventPresenceWindow = Duration(minutes: 2);

/// How often a member on the event (or a breakout) refreshes `last_seen`.
const Duration kAppEventHeartbeatInterval = Duration(seconds: 30);

/// `app_events` — in-app livestream events with chat and speed-networking
/// breakouts. Rules: members read published events; chat, presence and
/// rooms unlock at `opens_at`; rooms are written only by Cloud Functions.
class AppEventRepository {
  AppEventRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    FirebaseFunctions? functions,
    UserProfileRepository? users,
  })  : _db = firestore ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _functions = functions ?? FirebaseFunctions.instanceFor(region: 'us-central1'),
        _users = users ?? UserProfileRepository();

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  final FirebaseFunctions _functions;
  final UserProfileRepository _users;

  CollectionReference<Map<String, dynamic>> get _events => _db.collection('app_events');

  /// The caller's name / photo, cached per uid for chat and presence writes.
  static final Map<String, ({String name, String? photo})> _meCache = {};

  /// Events whose presence doc is known to already carry `joined_at`.
  static final Set<String> _joinedEvents = {};

  // ---- Events -------------------------------------------------------------

  /// Published events, soonest `opens_at` first (sorted here so no composite
  /// index is needed).
  Stream<List<AppEvent>> watchPublishedEvents() {
    return _events.where('status', isEqualTo: 'published').snapshots().map((s) {
      final list = s.docs.map((d) => AppEvent.fromDoc(d.id, d.data())).toList();
      list.sort((a, b) {
        final ta = a.opensAt, tb = b.opensAt;
        if (ta == null && tb == null) return 0;
        if (ta == null) return 1;
        if (tb == null) return -1;
        return ta.compareTo(tb);
      });
      return list;
    });
  }

  /// The event doc, or null when it does not exist. A draft (or missing)
  /// event is not readable by members, so this stream errors for them.
  Stream<AppEvent?> watchEvent(String eventId) {
    return _events.doc(eventId).snapshots().map((s) {
      final d = s.data();
      return d == null ? null : AppEvent.fromDoc(s.id, d);
    });
  }

  // ---- Livestream chat ----------------------------------------------------

  Stream<List<AppEventMessage>> watchMessages(String eventId) {
    return _events
        .doc(eventId)
        .collection('messages')
        .orderBy('created_at')
        .limitToLast(300)
        .snapshots()
        .map(_messages);
  }

  Future<void> sendMessage({required String eventId, required String text}) async {
    final me = _auth.currentUser?.uid;
    if (me == null) throw StateError('Not signed in');
    await _users.assertCallerNotContentSuspended();
    final who = await _me(me);
    await _events.doc(eventId).collection('messages').add({
      'sender_id': me,
      'author_name': who.name,
      'author_photo': who.photo,
      'text': text,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  // ---- Presence -----------------------------------------------------------

  /// Writes the caller's `presence/{uid}` heartbeat. `joined_at` is set only
  /// the first time (checked once per event per app run).
  Future<void> heartbeat(String eventId) async {
    final me = _auth.currentUser?.uid;
    if (me == null) return;
    final ref = _events.doc(eventId).collection('presence').doc(me);
    var addJoined = false;
    if (!_joinedEvents.contains(eventId)) {
      final snap = await ref.get();
      addJoined = snap.data()?['joined_at'] == null;
    }
    final who = await _me(me);
    await ref.set(
      {
        'uid': me,
        'name': who.name,
        'photo_url': who.photo,
        'last_seen': FieldValue.serverTimestamp(),
        if (addJoined) 'joined_at': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
    _joinedEvents.add(eventId);
  }

  /// How many members have a heartbeat inside [kAppEventPresenceWindow].
  /// An aggregate count (polled by the screen) rather than a live listener,
  /// so a full room doesn't fan every heartbeat out to every member.
  Future<int> countPresent(String eventId) async {
    final since = Timestamp.fromDate(DateTime.now().subtract(kAppEventPresenceWindow));
    final agg = await _events
        .doc(eventId)
        .collection('presence')
        .where('last_seen', isGreaterThanOrEqualTo: since)
        .count()
        .get();
    return agg.count ?? 0;
  }

  // ---- Breakout rooms -----------------------------------------------------

  /// Every room of this event the user is in (all rounds, open or closed —
  /// callers filter by round / status; no composite index).
  Stream<List<AppEventRoom>> watchMyRooms(String eventId, String uid) {
    return _events
        .doc(eventId)
        .collection('rooms')
        .where('participant_ids', arrayContains: uid)
        .snapshots()
        .map((s) => s.docs.map((d) => AppEventRoom.fromDoc(d.id, d.data())).toList());
  }

  Stream<AppEventRoom?> watchRoom(String eventId, String roomId) {
    return _events.doc(eventId).collection('rooms').doc(roomId).snapshots().map((s) {
      final d = s.data();
      return d == null ? null : AppEventRoom.fromDoc(s.id, d);
    });
  }

  Stream<List<AppEventMessage>> watchRoomMessages(String eventId, String roomId) {
    return _events
        .doc(eventId)
        .collection('rooms')
        .doc(roomId)
        .collection('messages')
        .orderBy('created_at')
        .limitToLast(300)
        .snapshots()
        .map(_messages);
  }

  Future<void> sendRoomMessage({required String eventId, required String roomId, required String text}) async {
    final me = _auth.currentUser?.uid;
    if (me == null) throw StateError('Not signed in');
    await _users.assertCallerNotContentSuspended();
    await _events.doc(eventId).collection('rooms').doc(roomId).collection('messages').add({
      'sender_id': me,
      'text': text,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  /// Opts in to keep talking. Returns `mutual` (another participant had
  /// already opted in — the server then opened the DM thread) and the DM
  /// thread ids it created.
  Future<({bool mutual, List<String> threadIds})> continueChat({required String eventId, required String roomId}) async {
    final res = await _functions
        .httpsCallable('continueAppEventChat')
        .call(<String, dynamic>{'eventId': eventId, 'roomId': roomId});
    final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : const <String, dynamic>{};
    final ids = data['threadIds'];
    return (
      mutual: data['mutual'] == true,
      threadIds: ids is List ? ids.whereType<String>().toList() : const <String>[],
    );
  }

  // ---- Helpers ------------------------------------------------------------

  List<AppEventMessage> _messages(QuerySnapshot<Map<String, dynamic>> s) => s.docs
      .map((d) => AppEventMessage.fromDoc(d.id, d.data()))
      .whereType<AppEventMessage>()
      .toList();

  Future<({String name, String? photo})> _me(String uid) async {
    final cached = _meCache[uid];
    if (cached != null) return cached;
    Map<String, dynamic>? d;
    try {
      d = await _users.getUserDoc(uid);
    } catch (_) {
      d = null;
    }
    final name = d == null ? (_auth.currentUser?.displayName?.trim() ?? '') : profileDisplayName(d).trim();
    final photo = d == null ? null : profileString(d['photo_url']);
    final who = (name: name.isNotEmpty ? name : 'Member', photo: photo ?? _auth.currentUser?.photoURL);
    if (d != null) _meCache[uid] = who;
    return who;
  }
}

/// Keeps the caller's presence heartbeat going while any in-app event screen
/// (the livestream or a breakout) is showing. Screens [acquire] on open and
/// [release] on close; the count stops the stacked livestream + breakout
/// screens from writing twice. Pauses while the app is in the background.
class AppEventPresence with WidgetsBindingObserver {
  AppEventPresence._();
  static final AppEventPresence instance = AppEventPresence._();

  final _repo = AppEventRepository();
  final Map<String, int> _holders = {};
  Timer? _timer;
  bool _observing = false;
  bool _foreground = true;

  void acquire(String eventId) {
    _holders[eventId] = (_holders[eventId] ?? 0) + 1;
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    if (_holders[eventId] == 1) _beat(eventId);
    _ensureTimer();
  }

  void release(String eventId) {
    final n = (_holders[eventId] ?? 0) - 1;
    if (n <= 0) {
      _holders.remove(eventId);
    } else {
      _holders[eventId] = n;
    }
    if (_holders.isEmpty) {
      _timer?.cancel();
      _timer = null;
      if (_observing) {
        WidgetsBinding.instance.removeObserver(this);
        _observing = false;
      }
    }
  }

  void _ensureTimer() {
    if (_timer != null || _holders.isEmpty || !_foreground) return;
    _timer = Timer.periodic(kAppEventHeartbeatInterval, (_) {
      for (final id in _holders.keys.toList()) {
        _beat(id);
      }
    });
  }

  void _beat(String eventId) {
    unawaited(_repo.heartbeat(eventId).catchError((Object _) {
      // Best-effort: a missed beat only means a later "N here" undercounts.
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg == _foreground) return;
    _foreground = fg;
    if (fg) {
      for (final id in _holders.keys) {
        _beat(id);
      }
      _ensureTimer();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }
}
