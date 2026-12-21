import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../community/community_screen.dart';
import '../community/rakshak_screen.dart';
import '../guardians/guardian_requests.dart';
import '../phase3/bookings_screen.dart';
import '../settings/plans_screen.dart';

/// The page a Phase 2 notification belongs to (null: nothing to open).
Widget? noticePage(String? type) => switch (type) {
      'community_status' => const MyReportsScreen(),
      'rakshak_status' => const RakshakScreen(),
      'plan_status' => const PlansScreen(),
      'booking_status' => const BookingsScreen(),
      _ => null,
    };

/// A guardian alert (this user is someone's guardian): the invite or live-map link to open.
/// Only web links; anything else gives null.
Uri? guardianAlertLink(Map<String, dynamic> data) {
  if (data['type'] != 'guardian_alert') return null;
  final link = Uri.tryParse('${data['url'] ?? ''}');
  if (link == null || !(link.isScheme('https') || link.isScheme('http')) || link.host.isEmpty) {
    return null;
  }
  return link;
}

/// The web link inside a notification text, with what opening it does ("Open live map", ...).
(String, String)? noticeLink(String? body) {
  final m = RegExp(r'https?://[^\s]+').firstMatch(body ?? '');
  if (m == null) return null;
  final url = m.group(0)!.replaceAll(RegExp(r'[.,;)]+$'), '');
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return null;
  final label = uri.path.startsWith('/l/')
      ? 'Open live map'
      : uri.path.startsWith('/i/')
          ? 'Open invite'
          : 'Open link';
  return (label, url);
}

/// The bell on Home: notifications this phone received, and where each guardian invite stands.
/// (SOS and journeys are in the History tab, not here.)
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  late final AppState _state = AppScope.read(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _state.markNoticesSeen());
    _state.refreshGuardians(quiet: true).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final notices = state.notices;
    final guardians = state.guardians;
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications')),
      body: notices.isEmpty && guardians.isEmpty && state.guardianRequests.isEmpty
          ? const Center(
              child: EmptyState(
                icon: Icons.notifications_none_rounded,
                text: 'No notifications yet.\nGuardian replies and check-in alerts will appear here.',
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                const GuardianRequests(),
                if (notices.isNotEmpty) ...[
                  const SectionLabel('Recent'),
                  AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(children: [
                      for (final (i, n) in notices.indexed) ...[
                        if (i > 0) const Divider(height: 1, thickness: 1, indent: 68, color: Color(0xFFF0ECE7)),
                        _NoticeRow(n),
                      ],
                    ]),
                  ),
                  const SizedBox(height: 20),
                ],
                if (guardians.isNotEmpty) ...[
                  const SectionLabel('Guardian invites'),
                  AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(children: [
                      for (final (i, g) in guardians.indexed) ...[
                        if (i > 0) const Divider(height: 1, thickness: 1, indent: 68, color: Color(0xFFF0ECE7)),
                        _Row(
                          icon: switch (g.status) {
                            'accepted' => Icons.how_to_reg_outlined,
                            'declined' => Icons.person_off_outlined,
                            _ => Icons.schedule,
                          },
                          color: switch (g.status) {
                            'accepted' => AppColors.green,
                            'declined' => AppColors.muted,
                            _ => AppColors.amber,
                          },
                          title: switch (g.status) {
                            'accepted' => '${g.name} accepted your invite',
                            'declined' => '${g.name} declined your invite',
                            _ => '${g.name} has not answered your invite yet',
                          },
                          body: switch (g.status) {
                            'accepted' => 'They will get your SOS alerts and can follow your journeys.',
                            'declined' => 'They will not get your alerts.',
                            _ => 'SOS alerts still reach them. You can send the invite again from Guardians.',
                          },
                        ),
                      ],
                    ]),
                  ),
                ],
              ],
            ),
    );
  }
}

class _NoticeRow extends StatelessWidget {
  const _NoticeRow(this.n);
  final AppNotice n;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (n.type) {
      'guardian_status' => (Icons.people_outline, AppColors.green),
      'show_call_112' => (Icons.call_outlined, AppColors.red),
      'checkin_no_reply' => (Icons.warning_amber_rounded, AppColors.amber),
      'community_status' => (Icons.groups_outlined, AppColors.red),
      'rakshak_status' => (Icons.volunteer_activism_outlined, AppColors.red),
      'plan_status' => (Icons.workspace_premium_outlined, AppColors.red),
      'booking_status' => (Icons.event_available_outlined, AppColors.red),
      _ => (Icons.notifications_none_rounded, AppColors.red),
    };
    final page = noticePage(n.type);
    if (page != null) {
      final row = _Row(icon: icon, color: color, title: n.title, body: n.body, time: ago(n.at));
      return InkWell(onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => page)), child: row);
    }
    // A guardian alert carries a link (live map or invite): the whole row opens it, so a guardian
    // who missed the SMS can still follow the journey from here.
    final link = noticeLink(n.body);
    if (link == null) return _Row(icon: icon, color: color, title: n.title, body: n.body, time: ago(n.at));
    final (label, text) = link;
    return InkWell(
      key: const Key('notice-link'),
      onTap: () => launchUrl(Uri.parse(text), mode: LaunchMode.externalApplication),
      child: _Row(
        icon: icon,
        color: color,
        title: n.title,
        body: n.body!.replaceAll(text, '').replaceAll(RegExp(r'\s+'), ' ').trim(),
        time: ago(n.at),
        action: label,
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.color, required this.title, this.body, this.time, this.action});
  final IconData icon;
  final Color color;
  final String title;
  final String? body;
  final String? time;

  /// A tappable hint under the text ('Open live map').
  final String? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconTile(icon, color: color),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, height: 1.3)),
                ),
                if (time != null) ...[
                  const SizedBox(width: 8),
                  Text(time!, style: const TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.6)),
                ],
              ]),
              if (body != null && body!.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(body!, style: const TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35)),
              ],
              if (action != null) ...[
                const SizedBox(height: 8),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.open_in_new, size: 16, color: AppColors.red),
                  const SizedBox(width: 6),
                  Text(action!, style: const TextStyle(color: AppColors.red, fontSize: 14.5, fontWeight: FontWeight.w700)),
                ]),
              ],
            ]),
          ),
        ]),
      );
}
