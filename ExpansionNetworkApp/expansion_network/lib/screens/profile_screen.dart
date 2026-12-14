import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../analytics/expansion_analytics.dart';
import '../models/community_event.dart';
import '../profile/profile_edit_sections.dart';
import '../profile/profile_utils.dart';
import '../services/events_repository.dart';
import '../services/push_notifications_service.dart';
import '../services/user_profile_repository.dart';
import '../theme/cosmic.dart';
import '../theme/expansion_board.dart';
import '../utils/relative_time.dart';
import '../utils/staff_claims.dart';
import '../widgets/profile_user_blocks.dart';

/// Profile tab — `users/{uid}` fields grouped like onboarding (steps 1–7).
///
/// Claude Design "Current app style" › AppProfile.dc.html.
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
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: Text('Sign in to view your profile.', style: Ex.lede)),
      );
    }

    final repo = UserProfileRepository();

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: repo.watchUserDoc(authUser.uid),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load profile.\n${snapshot.error}',
                  textAlign: TextAlign.center,
                  style: Ex.lede,
                ),
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(child: CircularProgressIndicator(color: Ex.red)),
          );
        }
        final doc = snapshot.data!;
        if (!doc.exists || doc.data() == null) {
          return Scaffold(
            backgroundColor: Colors.transparent,
            body: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Ex.gutter),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('No profile document yet.', style: Ex.lede),
                    const SizedBox(height: 16),
                    ExPill(
                      label: 'Complete onboarding',
                      expand: false,
                      onPressed: () => context.go('/onboarding'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final data = doc.data()!;
        return _ProfileBody(data: data, authUser: authUser);
      },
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
    final name = profileDisplayName(data);
    final subtitle = profileCohortSubtitle(data);
    final email = profileString(data['email']) ?? authUser.email ?? '';
    final photoUrl = profileString(data['photo_url']);
    final initials = profileInitials(data);

    final goals = profileStringList(data['business_goals']);
    final confident = profileStringList(data['confident_skills']);
    final desired = profileStringList(data['desired_skills']);
    final tribe = profileString(data['tribe']) ?? profileString(data['industry']);
    final businessLogoUrl = profileString(data['business_logo_url']);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const ExRedPlanet(),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                  child: Row(
                    children: [
                      // Obvious way back out of the Commons ("not intuitive to
                      // navigate out of this page back to the general page").
                      ExBackButton(
                        tooltip: 'Back to the MORTARVERSE',
                        onTap: () => context.canPop()
                            ? context.pop()
                            : context.go('/mortarverse'),
                      ),
                      const Spacer(),
                      _HeaderIcon(
                        icon: Icons.logout_rounded,
                        tooltip: 'Back to the MORTARVERSE',
                        onPressed: () {
                          unawaited(
                            ExpansionAnalytics.log('profile_exit_to_mortarverse_clicked', sourceScreen: 'profile'),
                          );
                          context.go('/mortarverse');
                        },
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(44, 44),
                        ),
                        onPressed: () async {
                          unawaited(
                            ExpansionAnalytics.log('profile_sign_out_clicked', sourceScreen: 'profile'),
                          );
                          // Detach this device's FCM token before sign-out so the backend
                          // stops targeting it (must run while currentUser is still set).
                          await PushNotificationsService().removeTokenForCurrentUser();
                          await FirebaseAuth.instance.signOut();
                          if (context.mounted) context.go('/');
                        },
                        child: Text('Sign out'.toUpperCase(), style: Ex.pill),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(Ex.gutter, 0, Ex.gutter, 100),
                  children: [
                    // Identity: 88px disc, 22/600 name, 12px muted line.
                    Row(
                      children: [
                        _ProfileDisc(photoUrl: photoUrl, initials: initials),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                name,
                                style: const TextStyle(
                                  fontFamily: Cosmic.fontFamily,
                                  fontSize: 22,
                                  height: 1.15,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.22,
                                  color: Colors.white,
                                ),
                              ),
                              if (subtitle != null) ...[
                                const SizedBox(height: 6),
                                Text(subtitle, style: Ex.meta),
                              ],
                              if (businessLogoUrl != null) ...[
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(14),
                                      child: CachedNetworkImage(
                                        imageUrl: businessLogoUrl,
                                        width: 40,
                                        height: 40,
                                        fit: BoxFit.cover,
                                        placeholder: (_, __) => Container(
                                          width: 40,
                                          height: 40,
                                          color: Ex.slot,
                                        ),
                                        errorWidget: (_, __, ___) => const SizedBox.shrink(),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    const Text('Business logo', style: Ex.meta),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: profileRoleAndBadgeChips(data),
                    ),
                    if (_featuredBadgeLine(data) != null) ...[
                      const SizedBox(height: 10),
                      Text(_featuredBadgeLine(data)!, style: Ex.meta),
                    ],
                    const SizedBox(height: 16),
                    // Edit profile / Member card — 44px pills, 8px apart.
                    Row(
                      children: [
                        Expanded(
                          child: Tooltip(
                            message: 'Edit all sections',
                            child: ExPill(
                              label: 'Edit profile',
                              kind: ExPillKind.outline,
                              height: 44,
                              onPressed: () => context.push('/profile/edit'),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Tooltip(
                            message: 'My Card',
                            child: ExPill(
                              label: 'Member card',
                              height: 44,
                              onPressed: () => context.push('/card'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 16,
                      children: [
                        ExTextLink(
                          label: 'View achievements',
                          color: Ex.gold,
                          bold: true,
                          center: false,
                          onTap: () => context.push('/profile/achievements'),
                        ),
                        FutureBuilder<bool>(
                          future: currentUserHasStaffClaim(),
                          builder: (context, staffSnap) {
                            if (staffSnap.data != true) return const SizedBox.shrink();
                            return ExTextLink(
                              label: 'Staff: user reports',
                              color: Ex.gold,
                              bold: true,
                              center: false,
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
                      ],
                    ),
                    _ProfileSection(
                      title: 'Identity & location',
                      onEdit: () => _pushEdit(context, ProfileEditSections.identity),
                      child: ProfileIdentitySection(
                        data: data,
                        email: email,
                        showEmail: true,
                      ),
                    ),
                    _ProfileSection(
                      title: 'Business goals',
                      onEdit: () => _pushEdit(context, ProfileEditSections.goals),
                      child: goals.isEmpty
                          ? const Text('No goals selected yet.', style: Ex.lede)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final g in goals)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text('• ', style: Ex.lede),
                                        Expanded(child: Text(g, style: Ex.lede)),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    // Design: "I offer" — teal chips.
                    _ProfileSection(
                      title: 'I offer',
                      editTooltip: 'Edit Skills you’re confident in',
                      onEdit: () => _pushEdit(context, ProfileEditSections.skillsConfident),
                      child: confident.isEmpty
                          ? const Text('None selected.', style: Ex.lede)
                          : Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [for (final s in confident) _SkillChip(s, color: Ex.teal)],
                            ),
                    ),
                    // Design: "I need" — pink chips.
                    _ProfileSection(
                      title: 'I need',
                      editTooltip: 'Edit Skills you want to acquire',
                      onEdit: () => _pushEdit(context, ProfileEditSections.skillsDesired),
                      child: desired.isEmpty
                          ? const Text('None selected.', style: Ex.lede)
                          : Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [for (final s in desired) _SkillChip(s, color: Ex.pink)],
                            ),
                    ),
                    _ProfileSection(
                      title: 'Tribe',
                      onEdit: () => _pushEdit(context, ProfileEditSections.industry),
                      child: Text(tribe ?? '—', style: Ex.lede),
                    ),
                    _ProfileSection(
                      title: 'Ideal work structure',
                      onEdit: () => _pushEdit(context, ProfileEditSections.work),
                      child: profileWorkStructureRows(data),
                    ),
                    _ProfileSection(
                      title: 'Profile links',
                      onEdit: () => _pushEdit(context, ProfileEditSections.links),
                      child: ProfileLinksSection(data: data),
                    ),
                    _ProfileSubmittedEventsSection(uid: authUser.uid),
                    const SizedBox(height: 24),
                    ProfileAchievementsCard(data: data),
                    const SizedBox(height: 16),
                    const ProfileCertificatesPlaceholderCard(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 44×44 header icon (design: 20px glyph, white).
class _HeaderIcon extends StatelessWidget {
  const _HeaderIcon({required this.icon, required this.tooltip, required this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: Colors.white),
      ),
    );
  }
}

/// The design's 88px photo disc: gold slot with the photo over it.
class _ProfileDisc extends StatelessWidget {
  const _ProfileDisc({required this.photoUrl, required this.initials});

  final String? photoUrl;
  final String initials;

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: 44,
      backgroundColor: Ex.gold,
      backgroundImage: photoUrl != null ? CachedNetworkImageProvider(photoUrl!) : null,
      child: photoUrl == null
          ? Text(
              initials,
              style: const TextStyle(
                fontFamily: Cosmic.fontFamily,
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: Color(0xFF6B6447),
              ),
            )
          : null,
    );
  }
}

/// Section label as the design writes it — 11/600, .24em, uppercase,
/// `rgba(255,255,255,.85)` — with the section's edit pencil beside it.
class _ProfileSection extends StatelessWidget {
  const _ProfileSection({
    required this.title,
    required this.child,
    this.onEdit,
    this.editTooltip,
  });

  final String title;
  final Widget child;
  final VoidCallback? onEdit;
  final String? editTooltip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(child: _SectionLabel(title)),
                if (onEdit != null)
                  IconButton(
                    onPressed: onEdit,
                    icon: const Icon(Icons.edit_outlined, size: 18, color: Ex.gold),
                    tooltip: editTooltip ?? 'Edit $title',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                  ),
              ],
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontFamily: Cosmic.fontFamily,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 2.64,
        color: Color(0xD9FFFFFF),
      ),
    );
  }
}

/// Skill chip — 12/600 black on teal (offer) or pink (need), 7×10, r14.
class _SkillChip extends StatelessWidget {
  const _SkillChip(this.label, {required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: Cosmic.fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.black,
        ),
      ),
    );
  }
}

class _ProfileSubmittedEventsSection extends StatelessWidget {
  const _ProfileSubmittedEventsSection({required this.uid});

  final String uid;

  @override
  Widget build(BuildContext context) {
    final repo = EventsRepository();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _SectionLabel('Events you submitted'),
          const SizedBox(height: 6),
          const Text(
            'Status only — reviews are done in Digital Curriculum.',
            style: Ex.meta,
          ),
          const SizedBox(height: 8),
          StreamBuilder<List<CommunityEvent>>(
            stream: repo.watchEventsCreatedBy(uid),
            builder: (context, snap) {
              if (snap.hasError) {
                return Text('Could not load events.\n${snap.error}', style: Ex.meta);
              }
              final list = snap.data ?? [];
              if (list.isEmpty) {
                return const Text('No events submitted from the app yet.', style: Ex.lede);
              }
              return Column(
                children: [
                  for (final e in list.take(12))
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF))),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(e.title, style: Ex.cardTitle),
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    e.memberSubmissionStatusLabel,
                                    if (e.isPublished && e.date != null) formatEventDate(e.date),
                                    if (e.createdAt != null) 'Submitted ${formatRelativeTime(e.createdAt!)}',
                                  ].where((s) => s.isNotEmpty).join(' · '),
                                  style: Ex.meta,
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: Ex.gold),
                            onPressed: () => context.push('/events/${e.id}'),
                            child: const Text(
                              'View',
                              style: TextStyle(
                                fontFamily: Cosmic.fontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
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
