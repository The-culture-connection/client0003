import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/network_member_hit.dart';
import '../services/user_profile_repository.dart';
import '../theme/expansion_redesign.dart';
import '../widgets/user_profile_modal.dart';

/// Start a new direct conversation by searching for a person.
///
/// Messages could only ever be started from someone's card elsewhere in the
/// app, so testers who opened the Messages tab with nobody to reply to had no
/// way forward. Reuses [UserProfileRepository.searchMembersByName] — the same
/// name search behind Explore's member lookup — so results are consistent
/// wherever you look someone up.
///
/// There is nothing to create here: opening the chat is enough, because
/// `dm_threads/{a_b}` is written by the first message sent (see [DmRepository]),
/// and the rules allow reading a thread that doesn't exist yet.
class NewMessageScreen extends StatefulWidget {
  const NewMessageScreen({super.key});

  @override
  State<NewMessageScreen> createState() => _NewMessageScreenState();
}

class _NewMessageScreenState extends State<NewMessageScreen> {
  final UserProfileRepository _profiles = UserProfileRepository();
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  String _query = '';
  bool _loading = false;
  List<NetworkMemberHit> _hits = const [];

  /// Guards against a slow early request landing after a later, narrower one.
  int _requestSeq = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      unawaited(ExpansionAnalytics.log('messages_new_started', sourceScreen: 'messages_new'));
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 280), () => _search(raw));
    final q = raw.trim();
    if (q.length < 2 && (_hits.isNotEmpty || _loading)) {
      setState(() {
        _query = q;
        _hits = const [];
        _loading = false;
      });
    } else {
      setState(() => _query = q);
    }
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    if (q.length < 2) return;
    final seq = ++_requestSeq;
    setState(() => _loading = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final hits = await _profiles.searchMembersByName(q, excludeUid: uid);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _hits = hits;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _hits = const [];
        _loading = false;
      });
    }
  }

  void _openChat(NetworkMemberHit hit) {
    unawaited(
      ExpansionAnalytics.log(
        'messages_new_thread_opened',
        entityId: hit.uid,
        sourceScreen: 'messages_new',
        attachmentType: 'dm',
      ),
    );
    // Replace rather than push: backing out of a brand-new chat should land on
    // the inbox, not on the search that got you there.
    context.pushReplacement('/messages/direct/${hit.uid}');
  }

  @override
  Widget build(BuildContext context) {
    return XrPage(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XrBackBar(
              title: 'New message',
              onBack: context.canPop() ? () => context.pop() : () => context.go('/commons/messages'),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text('Search for anyone in the network and start a conversation.', style: Xr.bodyText),
            ),
            Row(
              children: [
                Expanded(
                  child: XrSearchField(
                    controller: _controller,
                    focusNode: _focus,
                    hint: 'Search by first or last name',
                    onChanged: _onChanged,
                    onSubmitted: _search,
                  ),
                ),
                if (_query.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  XrIconButton(
                    icon: 'x',
                    tooltip: 'Clear',
                    round: true,
                    onTap: () {
                      _controller.clear();
                      _onChanged('');
                    },
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Expanded(child: _results()),
          ],
        ),
      ),
    );
  }

  Widget _results() {
    if (_loading) return const Align(alignment: Alignment.topCenter, child: XrLoading());
    if (_query.length < 2) {
      return ListView(
        padding: EdgeInsets.zero,
        children: const [XrEmpty('Find someone to message — type at least 2 characters of their first or last name.')],
      );
    }
    if (_hits.isEmpty) {
      return ListView(
        padding: EdgeInsets.zero,
        children: const [XrEmpty('No members match that search. Check the spelling, or try just their first name.')],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 40),
      itemCount: _hits.length,
      itemBuilder: (context, i) {
        final hit = _hits[i];
        final detail = [hit.profession, hit.locationLine]
            .where((s) => s != null && s.trim().isNotEmpty)
            .join(' · ');
        return XrListRow(
          onTap: () => _openChat(hit),
          last: i == _hits.length - 1,
          leading: GestureDetector(
            onTap: () => showUserProfileModal(context, userId: hit.uid),
            child: XrAvatar(name: hit.displayName, seed: hit.uid),
          ),
          title: hit.displayName,
          subtitle: detail,
          trailing: const XrIcon('msg', size: 18, color: Xr.muted),
        );
      },
    );
  }
}
