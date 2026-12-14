import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/network_member_hit.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import 'user_profile_modal.dart';

/// Opens the "start a new message" person search over [context].
///
/// Same search backend and UX as Explore's Network Search (name prefix query +
/// client-side token match, 400ms debounce, 2-char minimum); tapping a person
/// closes the sheet and opens their DM thread. Expansion redesign `.sheet`
/// with an `XrSearchField` and member `.list-row`s.
Future<void> showNewMessageSheet(BuildContext context) {
  unawaited(
    ExpansionAnalytics.log('messages_new_message_opened', sourceScreen: 'messages_inbox'),
  );
  return showXrSheet<void>(context, builder: (ctx) => const NewMessageSheet());
}

class NewMessageSheet extends StatefulWidget {
  const NewMessageSheet({super.key});

  @override
  State<NewMessageSheet> createState() => _NewMessageSheetState();
}

class _NewMessageSheetState extends State<NewMessageSheet> {
  final _users = UserProfileRepository();
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  bool _loading = false;
  List<NetworkMemberHit> _hits = const [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(value));
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    if (!mounted) return;
    setState(() {
      _query = q;
      if (q.length < 2) {
        _hits = const [];
        _loading = false;
      }
    });
    if (q.length < 2) return;
    setState(() => _loading = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final hits = await _users.searchMembersByName(q, excludeUid: uid);
      if (!mounted || _query != q) return;
      setState(() {
        _hits = hits;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hits = const [];
        _loading = false;
      });
    }
  }

  void _openChat(NetworkMemberHit hit) {
    unawaited(
      ExpansionAnalytics.log(
        'messages_new_message_person_selected',
        entityId: hit.uid,
        sourceScreen: 'messages_inbox',
      ),
    );
    Navigator.of(context).pop();
    // Thread is opened lazily — it's created on the first send, same as every
    // other entry point into the direct chat.
    context.push('/messages/direct/${hit.uid}');
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final maxH = mq.size.height - mq.viewInsets.bottom - mq.padding.top - 80;
    final height = math.max(240.0, math.min(mq.size.height * .75, maxH));
    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(child: Text('New message', style: Xr.h2)),
              XrIconButton(icon: 'x', tooltip: 'Close', onTap: () => Navigator.of(context).pop()),
            ],
          ),
          const SizedBox(height: 14),
          XrSearchField(
            controller: _controller,
            autofocus: true,
            hint: 'Search members by first or last name',
            onChanged: _onChanged,
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                if (_loading)
                  const XrLoading()
                else if (_query.length < 2)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('Type at least 2 characters to find someone to message.', style: Xr.bodyText),
                  )
                else if (_hits.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text('No members match that search.', style: Xr.bodyText),
                  )
                else
                  for (var i = 0; i < _hits.length; i++) _personRow(_hits[i], last: i == _hits.length - 1),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _personRow(NetworkMemberHit hit, {required bool last}) {
    final subtitle = [
      if (hit.profession != null && hit.profession!.isNotEmpty) hit.profession!,
      if (hit.locationLine != null && hit.locationLine!.isNotEmpty) hit.locationLine!,
    ].join(' · ');
    return XrListRow(
      onTap: () => _openChat(hit),
      last: last,
      leading: GestureDetector(
        onTap: () => showUserProfileModal(context, userId: hit.uid),
        child: XrAvatar(name: hit.displayName, seed: hit.uid),
      ),
      title: hit.displayName,
      subtitle: subtitle,
      trailing: const XrIcon('msg', size: 18, color: Xr.muted),
    );
  }
}
