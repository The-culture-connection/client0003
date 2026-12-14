import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../profile/profile_utils.dart';
import '../services/events_repository.dart';
import '../services/push_notifications_service.dart';
import '../services/user_profile_repository.dart';
import '../widgets/expansion_back.dart';
import '../theme/expansion_redesign.dart';
import '../utils/relative_time.dart';
import '../utils/staff_claims.dart';
import '../widgets/user_profile_modal.dart';

/// Your own profile (Commons › Profile) — Expansion redesign `VIEWS.me` /
/// `profileView(me, mine=true)`. The Commons shell paints the field and the
/// floating tab bar; this screen stays transparent.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (FirebaseAuth.instance.currentUser != null) {
        unawaited(ExpansionAnalytics.log('profile_tab_started', sourceScreen: 'profile'));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null) {
      return const _Frame(children: [XrEmpty('Sign in to view your profile.')]);
    }

    final repo = UserProfileRepository();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: repo.watchUserDoc(authUser.uid),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _Frame(children: [XrEmpty('Could not load profile.\n${snapshot.error}')]);
        }
        if (!snapshot.hasData) {
          return const _Frame(children: [XrLoading()]);
        }
        final doc = snapshot.data!;
        if (!doc.exists || doc.data() == null) {
          return _Frame(
            children: [
              XrEmpty(
                'No profile document yet.',
                action: XrPill(label: 'Complete onboarding', onPressed: () => context.go('/onboarding')),
              ),
            ],
          );
        }

        final data = doc.data()!;
        return _ProfileBody(data: data, authUser: authUser);
      },
    );
  }
}

/// Transparent tab-root frame: back bar + padded scroll content.
class _Frame extends StatelessWidget {
  const _Frame({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, Xr.tabClearance),
          children: [
            XrBackBar(
              title: 'Your profile',
              // Obvious way back out of the Commons ("not intuitive to
              // navigate out of this page back to the general page").
              onBack: () => backToExpansion(context),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _ProfileBody extends StatelessWidget {
  const _ProfileBody({required this.data, required this.authUser});

  final Map<String, dynamic> data;
  final User authUser;

  void _pushEdit(BuildContext context, String section) {
    context.push('/profile/edit?section=$section');
  }

  @override
  Widget build(BuildContext context) {
    final email = profileString(data['email']) ?? authUser.email ?? '';
    final featured = _featuredBadgeLine(data);
    final complete = isProfileFullyComplete(data);

    return _Frame(
      children: [
        ExpansionProfileView(
          data: data,
          uid: authUser.uid,
          email: email,
          showEmail: true,
          onEditSection: (s) => _pushEdit(context, s),
          belowCaption: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (featured != null) ...[
                const SizedBox(height: 10),
                Text(featured, textAlign: TextAlign.center, style: Xr.captionPlain),
              ],
              if (!complete) ...[
                const SizedBox(height: 16),
                XrChip(
                  onTap: () => context.push('/profile/edit'),
                  child: const Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Your profile isn’t finished yet',
                          style: TextStyle(fontFamily: Xr.font, fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white),
                        ),
                      ),
                      Text('Finish your profile →', style: TextStyle(fontFamily: Xr.font, fontSize: 10.5, fontWeight: FontWeight.w300, color: Xr.accentText)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              // Edit profile / Member card — the mockup's dock pair, kept
              // inline because the Commons tab bar owns the bottom edge.
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: 'Edit all sections',
                      child: XrPill(label: 'Edit profile', icon: 'edit', block: true, onPressed: () => context.push('/profile/edit')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Tooltip(
                      message: 'My Card',
                      child: XrPill(
                        label: 'Member card',
                        icon: 'ticket',
                        kind: XrPillKind.ghost,
                        block: true,
                        onPressed: () => context.push('/card'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        _ProfileSubmittedEventsSection(uid: authUser.uid),
        const XrSerifCap('Account'),
        XrListRow(
          leading: const XrIcon('star', color: Xr.accentText),
          title: 'View achievements',
          trailing: const XrIcon('chev', size: 18, color: Xr.muted),
          onTap: () => context.push('/profile/achievements'),
        ),
        FutureBuilder<bool>(
          future: currentUserHasStaffClaim(),
          builder: (context, staffSnap) {
            if (staffSnap.data != true) return const SizedBox.shrink();
            return XrListRow(
              leading: const XrIcon('lock', color: Xr.accentText),
              title: 'Staff: user reports',
              trailing: const XrIcon('chev', size: 18, color: Xr.muted),
              onTap: () {
                unawaited(
                  ExpansionAnalytics.log(
                    'profile_staff_reports_clicked',
                    sourceScreen: 'profile',
                  ),
                );
                context.push('/admin/reports');
              },
            );
          },
        ),
        XrListRow(
          leading: const XrIcon('compass', color: Xr.accentText),
          title: 'Back to the MORTARVERSE',
          trailing: const XrIcon('chev', size: 18, color: Xr.muted),
          onTap: () {
            unawaited(
              ExpansionAnalytics.log('profile_exit_to_mortarverse_clicked', sourceScreen: 'profile'),
            );
            context.go('/mortarverse');
          },
        ),
        XrListRow(
          leading: const XrIcon('back', color: Xr.accentText),
          title: 'Sign out',
          last: true,
          onTap: () async {
            unawaited(
              ExpansionAnalytics.log('profile_sign_out_clicked', sourceScreen: 'profile'),
            );
            // Detach this device's FCM token before sign-out so the backend
            // stops targeting it (must run while currentUser is still set).
            await PushNotificationsService().removeTokenForCurrentUser();
            await FirebaseAuth.instance.signOut();
            if (context.mounted) context.go('/');
          },
        ),
      ],
    );
  }
}

class _ProfileSubmittedEventsSection extends StatelessWidget {
  const _ProfileSubmittedEventsSection({required this.uid});

  final String uid;

  @override
  Widget build(BuildContext context) {
    final repo = EventsRepository();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const XrSerifCap('Events you submitted'),
        const Text('Status only — reviews are done in Digital Curriculum.', style: Xr.captionPlain),
        const SizedBox(height: 4),
        StreamBuilder<List<CommunityEvent>>(
          stream: repo.watchEventsCreatedBy(uid),
          builder: (context, snap) {
            if (snap.hasError) {
              return Text('Could not load events.\n${snap.error}', style: Xr.captionPlain);
            }
            final list = (snap.data ?? []).take(12).toList();
            if (list.isEmpty) {
              return const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No events submitted from the app yet.', style: Xr.bodyText),
              );
            }
            return Column(
              children: [
                for (var i = 0; i < list.length; i++)
                  XrListRow(
                    leading: list[i].date != null ? XrDateBadge(date: list[i].date!) : const XrIcon('cal', color: Xr.gold),
                    title: list[i].title,
                    subtitle: [
                      list[i].memberSubmissionStatusLabel,
                      if (list[i].isPublished && list[i].date != null) formatEventDate(list[i].date),
                      if (list[i].createdAt != null) 'Submitted ${formatRelativeTime(list[i].createdAt!)}',
                    ].where((s) => s.isNotEmpty).join(' · '),
                    trailing: const XrIcon('chev', size: 18, color: Xr.muted),
                    last: i == list.length - 1,
                    onTap: () => context.push('/events/${list[i].id}'),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

String? _featuredBadgeLine(Map<String, dynamic> data) {
  final b = data['badges'];
  if (b is! Map) return null;
  final id = b['featured_badge_id'];
  if (id is String && id.isNotEmpty) {
    return 'Featured badge: $id';
  }
  return null;
}
