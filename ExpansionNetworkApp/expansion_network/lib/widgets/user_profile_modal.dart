import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/feed_post.dart';
import '../profile/profile_edit_sections.dart';
import '../profile/profile_utils.dart';
import '../services/feed_posts_repository.dart';
import '../services/user_profile_repository.dart';
import '../services/user_reports_repository.dart';
import '../theme/expansion_redesign.dart';

/// Opens a member's profile — the redesign's `VIEWS.profile` — as a full page
/// (`/members/:userId`). Kept under its old name so every caller (feed,
/// groups, events, messages, matching) opens the same page.
Future<void> showUserProfileModal(BuildContext context, {required String userId}) async {
  if (userId.isEmpty) return;
  unawaited(ExpansionAnalytics.log('user_profile_modal_opened', entityId: userId, sourceScreen: 'user_profile_modal'));
  await GoRouter.of(context).push('/members/$userId');
}

/// Report sheet — owns its [TextEditingController] so dispose order matches
/// the widget tree (avoids controller races when popping the route).
class _ReportMemberSheet extends StatefulWidget {
  const _ReportMemberSheet();

  @override
  State<_ReportMemberSheet> createState() => _ReportMemberSheetState();
}

class _ReportMemberSheetState extends State<_ReportMemberSheet> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final r = _controller.text.trim();
    if (r.isEmpty) {
      setState(() => _error = 'Please describe what we should review.');
      return;
    }
    if (r.length > 4000) {
      setState(() => _error = 'Please shorten your report (max 4000 characters).');
      return;
    }
    setState(() => _error = null);
    Navigator.of(context).pop<String>(r);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Report member', style: Xr.h2),
          const XrLabel('What should we review?'),
          XrTextArea(
            controller: _controller,
            hint: 'Describe the issue…',
            minLines: 4,
            maxLines: 8,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontFamily: Xr.font, fontSize: 12, color: Xr.accentText)),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: XrPill(
                  label: 'Cancel',
                  kind: XrPillKind.ghost,
                  block: true,
                  onPressed: () => Navigator.of(context).pop<String?>(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: XrPill(label: 'Submit', block: true, onPressed: _submit)),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _openReportFlow(BuildContext context, {required String reportedUserId}) async {
  final reason = await showXrSheet<String?>(
    context,
    builder: (ctx) => const _ReportMemberSheet(),
  );
  if (reason == null || reason.isEmpty) return;
  try {
    await UserReportsRepository().submitReport(reportedUserId: reportedUserId, reason: reason);
    unawaited(
      ExpansionAnalytics.log(
        'user_profile_modal_report_submitted',
        entityId: reportedUserId,
        sourceScreen: 'user_profile_modal',
      ),
    );
    if (!context.mounted) return;
    showXrToast(context, 'Thanks — our team will review.');
  } catch (e) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
  }
}

/// Mockup `VIEWS.profile`: back bar with a `more` button, `profileView()`,
/// and a dock with the member actions that really exist (Message; the
/// mockup's Connect has no backend and is cut). Report lives in `more`.
class MemberProfileScreen extends StatelessWidget {
  const MemberProfileScreen({super.key, required this.userId});

  final String userId;

  @override
  Widget build(BuildContext context) {
    final me = FirebaseAuth.instance.currentUser?.uid;
    final canAct = me != null && userId.isNotEmpty && userId != me;

    Widget page(List<Widget> children, {bool dock = false}) {
      return XrPage(
        dock: dock
            ? XrPill(
                label: 'Message',
                icon: 'msg',
                block: true,
                onPressed: () {
                  unawaited(
                    ExpansionAnalytics.log(
                      'user_profile_modal_message_clicked',
                      entityId: userId,
                      sourceScreen: 'user_profile_modal',
                      attachmentType: 'dm',
                    ),
                  );
                  context.push('/messages/direct/$userId');
                },
              )
            : null,
        child: ListView(
          padding: EdgeInsets.fromLTRB(Xr.gutter, Xr.viewTop, Xr.gutter, dock ? 120 : 40),
          children: [
            XrBackBar(
              trailing: canAct
                  ? XrIconButton(
                      icon: 'more',
                      tooltip: 'More',
                      onTap: () => showXrMenu(
                        context,
                        items: [
                          XrMenuItem(
                            icon: 'mega',
                            label: 'Report member',
                            destructive: true,
                            onTap: () => _openReportFlow(context, reportedUserId: userId),
                          ),
                        ],
                      ),
                    )
                  : null,
            ),
            ...children,
          ],
        ),
      );
    }

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: UserProfileRepository().watchUserDoc(userId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return page([XrEmpty('Could not load profile.\n${snapshot.error}')]);
        }
        if (!snapshot.hasData) return page(const [XrLoading()]);
        final data = snapshot.data!.data();
        if (data == null) return page(const [XrEmpty('No profile for this member yet.')]);
        return page(
          [ExpansionProfileView(data: data, uid: userId, email: profileString(data['email']) ?? '')],
          dock: canAct,
        );
      },
    );
  }
}

/// The redesign's `profileView()`, field for field: centred large avatar,
/// 24px name, role line, "place · class" caption, the five-row `.infocard`
/// (business, location, class, skills, looking for) and a "Recent" chip with
/// the member's latest post. Used for other members (read-only) and for your
/// own profile, where [onEditSection] makes each row open that section of
/// Edit profile.
class ExpansionProfileView extends StatelessWidget {
  const ExpansionProfileView({
    super.key,
    required this.data,
    required this.uid,
    required this.email,
    this.showEmail = false,
    this.onEditSection,
    this.belowCaption,
  });

  final Map<String, dynamic> data;
  final String uid;
  final String email;

  /// Own profile: an email row (only you see it).
  final bool showEmail;

  /// Own profile only: opens `/profile/edit?section=<id>`.
  final ValueChanged<String>? onEditSection;

  /// Extra content between the header and the info card (own profile's
  /// "Finish your profile" chip — the mockup's completeness chip).
  final Widget? belowCaption;

  bool get _mine => onEditSection != null;

  VoidCallback? _edit(String section) => onEditSection == null ? null : () => onEditSection!(section);

  @override
  Widget build(BuildContext context) {
    final name = profileDisplayName(data);
    final photoUrl = profileString(data['photo_url']);
    final profession = profileString(data['profession']);
    final company = profileString(data['company_name']);
    final location = [profileString(data['city']), profileString(data['state'])].whereType<String>().join(', ');
    final notInCohort = data['not_in_cohort'] == true;
    final cohortId = profileString(data['cohort_id']);
    final gradProgram = profileString(data['graduated_city_program']);
    final confident = profileStringList(data['confident_skills']);
    final desired = profileStringList(data['desired_skills']);

    final cls = notInCohort ? null : (cohortId != null ? 'Cohort $cohortId' : null);
    // `m.role` — "Founder, Carter Candle Co."
    final roleLine = [profession, company].whereType<String>().join(', ');
    // `m.hood · m.cls`
    final captionLine = [if (location.isNotEmpty) location, ?cls].join(' · ');

    final rows = <(String, String, String?, String?)>[];
    void row(String icon, String title, String? subtitle, String section) => rows.add((icon, title, subtitle, section));

    if (company != null) {
      row('store', company, profession, ProfileEditSections.identity);
    } else if (_mine) {
      row('store', 'Business', 'Add your business or company name', ProfileEditSections.identity);
    }
    if (location.isNotEmpty) {
      row('pin', location, null, ProfileEditSections.identity);
    } else if (_mine) {
      row('pin', 'Location', 'Add your city and state', ProfileEditSections.identity);
    }
    if (cls != null || notInCohort || gradProgram != null) {
      row('grad', cls ?? (notInCohort ? 'Not in a cohort' : 'MORTAR'),
          gradProgram != null ? 'City program graduated: $gradProgram' : null, ProfileEditSections.identity);
    } else if (_mine) {
      row('grad', 'Class', 'Add your cohort', ProfileEditSections.identity);
    }
    if (confident.isNotEmpty || _mine) {
      row('spark', 'Skills', confident.isEmpty ? 'Add skills you’re confident in' : confident.join(' · '),
          ProfileEditSections.skillsConfident);
    }
    if (desired.isNotEmpty || _mine) {
      row('swap', 'Looking for', desired.isEmpty ? 'Add skills you want to acquire' : desired.join(', '),
          ProfileEditSections.skillsDesired);
    }
    if (showEmail) row('at', email.isEmpty ? '—' : email, 'Email · only you see this', '');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: XrAvatar(photoUrl: photoUrl, name: name, seed: uid, size: XrAvatarSize.lg)),
        const SizedBox(height: 14),
        Text(name, textAlign: TextAlign.center, style: Xr.headline.copyWith(fontSize: 24)),
        if (roleLine.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(roleLine, textAlign: TextAlign.center, style: Xr.bodyText),
        ],
        if (captionLine.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(captionLine, textAlign: TextAlign.center, style: Xr.captionPlain),
        ],
        ?belowCaption,
        if (rows.isNotEmpty) ...[
          const SizedBox(height: 16),
          XrInfoCard(
            rows: [
              for (var i = 0; i < rows.length; i++)
                XrInfoRow(
                  icon: rows[i].$1,
                  title: rows[i].$2,
                  subtitle: rows[i].$3,
                  last: i == rows.length - 1,
                  onTap: rows[i].$4 == null || rows[i].$4!.isEmpty ? null : _edit(rows[i].$4!),
                ),
            ],
          ),
        ],
        _RecentPost(uid: uid),
      ],
    );
  }
}

/// Mockup "Recent" — the member's latest feed post in a chip, with its
/// heart and reply counts. Hidden when they have not posted.
class _RecentPost extends StatelessWidget {
  const _RecentPost({required this.uid});

  final String uid;

  @override
  Widget build(BuildContext context) {
    final repo = FeedPostsRepository();
    return StreamBuilder<FeedPost?>(
      stream: repo.watchLatestPostByAuthor(uid),
      builder: (context, snap) {
        final p = snap.data;
        if (p == null) return const SizedBox.shrink();
        final text = [p.postTitle, p.postDetails].where((s) => s.trim().isNotEmpty).join(' — ');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const XrSerifCap('Recent'),
            XrChip(
              onTap: () => context.push('/feed/post/${p.id}'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: Xr.bodyText.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const XrIcon('heart', size: 12, color: Xr.muted),
                      const SizedBox(width: 4),
                      StreamBuilder<int>(
                        stream: repo.watchPostLikeCount(p.id),
                        builder: (context, s) => Text('${s.data ?? 0}', style: Xr.captionPlain),
                      ),
                      Text(' · ', style: Xr.captionPlain),
                      StreamBuilder<int>(
                        stream: repo.watchReplyCount(p.id),
                        builder: (context, s) {
                          final n = s.data ?? 0;
                          return Text('$n ${n == 1 ? 'reply' : 'replies'}', style: Xr.captionPlain);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
