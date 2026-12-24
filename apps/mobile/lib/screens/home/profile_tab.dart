import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../auth/profile_screen.dart';
import '../community/rakshak_screen.dart';
import '../daily/daily_location_screen.dart';
import '../help/help_screen.dart';
import '../history/history_screen.dart';
import '../phase3/bookings_screen.dart';
import '../phase3/nearby_screen.dart';
import '../phase4/safe_places_screen.dart';
import '../phase4/services_screens.dart';
import '../phase4/support_screens.dart';
import '../phase4/tools_screen.dart';
import '../phase5/ai_check_screen.dart';
import '../phase5/meetings_screen.dart';
import '../settings/plans_screen.dart';
import '../settings/settings_screen.dart';
import '../settings/sos_triggers_screen.dart';
import '../setup/safety_setup_screen.dart';

/// The Profile tab (design 87): your card, the main places in the app, and Log out.
/// Tools that the design reaches from inside other screens are under "More" so nothing is lost.
class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final me = state.me;
    void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    final accepted = state.guardians.where((g) => g.status == 'accepted').length;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, 0.3], colors: [Color(0xFFF7C5CB), AppColors.cream]),
      ),
      child: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            if (me != null) ...[
              InkWell(
                onTap: () => open(const ProfileScreen(fromSettings: true)),
                child: Row(children: [
                  Container(
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                    child: ProfileAvatar(name: me.name ?? '', photoUrl: me.photoUrl, localPhoto: state.localPhoto, size: 66),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(me.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                      const SizedBox(height: 2),
                      Text(prettyPhone(me.phone), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.ink, fontSize: 14, fontWeight: FontWeight.w500)),
                      const SizedBox(height: 3),
                      const Text('Update personal info ›', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.red, fontSize: 13, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ]),
              ),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: _Stat('$accepted', accepted == 1 ? 'Guardian' : 'Guardians')),
                const SizedBox(width: 10),
                Expanded(child: _Stat('${state.guardians.where((g) => g.status != 'accepted' && g.status != 'declined').length}', 'Invited')),
              ]),
              const SizedBox(height: 18),
            ],
          MenuGroup(children: [
            MenuRow(
              icon: Icons.gpp_good_outlined,
              title: 'Safety setup',
              subtitle: accepted > 0 ? 'Open to check your setup' : '2 steps left',
              onTap: () => open(const SafetySetupScreen()),
            ),
            MenuRow(icon: Icons.sensors, title: 'SOS triggers', subtitle: 'Button, shake, voice', onTap: () => open(const SosTriggersScreen())),
            MenuRow(icon: Icons.schedule, title: 'My journeys', subtitle: 'Journeys and SOS alerts', onTap: () => open(const HistoryScreen())),
            if (state.feature('daily_location'))
              MenuRow(
                icon: Icons.location_on_outlined,
                title: 'Full-day location',
                subtitle: state.daily.enabled ? 'On, kept for ${state.daily.retentionDays} days' : 'Off',
                onTap: () => open(const DailyLocationScreen()),
              ),
            if (state.feature3('bookings'))
              MenuRow(icon: Icons.gpp_good_outlined, title: 'My bookings', subtitle: 'Rakshak visits', onTap: () => open(const BookingsScreen())),
          ]),
          MenuGroup(children: [
            if (state.feature('plans'))
              MenuRow(icon: Icons.star_outline, title: 'Plans', subtitle: 'You are on Basic', onTap: () => open(const PlansScreen())),
            MenuRow(icon: Icons.tune, title: 'Settings', subtitle: 'Language, privacy, permissions', onTap: () => open(const SettingsScreen())),
            MenuRow(icon: Icons.phone_outlined, title: 'Help and support', subtitle: 'Report a problem', onTap: () => open(const HelpScreen())),
          ]),
          if (state.feature3('nearby') ||
              state.feature('rakshak') ||
              state.feature4('safe_meetings') ||
              state.feature4('legal_support') ||
              state.feature4('safe_route') ||
              state.feature4('school') ||
              state.feature4('smart_glasses') ||
              state.feature4('night_mode') ||
              state.feature4('ai_safety') ||
              state.feature4('safe_places') ||
              state.feature4('women_safety'))
            MenuGroup(label: 'More tools', children: [
              MenuRow(icon: Icons.place_outlined, title: 'Saved places', onTap: () => open(const SavedPlacesScreen())),
              if (state.feature('daily_location'))
                MenuRow(icon: Icons.timeline, title: 'My timeline', onTap: () => open(const TimelineScreen())),
              if (state.feature3('nearby'))
                MenuRow(icon: Icons.shield_moon_outlined, title: 'Rakshaks near you', onTap: () => open(const NearbyScreen())),
              if (state.feature('rakshak'))
                MenuRow(icon: Icons.volunteer_activism_outlined, title: 'Become a Rakshak', onTap: () => open(const RakshakScreen())),
              if (state.feature4('women_safety'))
                MenuRow(icon: Icons.woman, title: 'Women safety', onTap: () => open(const WomenSafetyScreen())),
              if (state.feature4('legal_support'))
                MenuRow(icon: Icons.balance, title: "Men's safety and legal", onTap: () => open(const LegalSupportScreen())),
              if (state.feature4('safe_meetings'))
                MenuRow(icon: Icons.event_available_outlined, title: 'Safe meetings', onTap: () => open(const SafeMeetingsScreen())),
              if (state.feature4('safe_route'))
                MenuRow(icon: Icons.alt_route, title: 'Safer route', onTap: () => open(const SafeRouteScreen())),
              if (state.feature4('school'))
                MenuRow(icon: Icons.school_outlined, title: 'School updates', onTap: () => open(const SchoolsScreen())),
              if (state.feature4('smart_glasses'))
                MenuRow(icon: Icons.videocam_outlined, title: 'Smart glasses', onTap: () => open(const GlassesScreen())),
              if (state.feature4('night_mode'))
                MenuRow(icon: Icons.nightlight_outlined, title: 'Night mode', onTap: () => open(const ToolsScreen())),
              if (state.feature4('safe_places'))
                MenuRow(icon: Icons.local_police_outlined, title: 'Safe places', onTap: () => open(const SafePlacesScreen())),
              if (state.feature4('ai_safety'))
                MenuRow(icon: Icons.fact_check_outlined, title: 'Message check', onTap: () => open(const AiCheckScreen())),
            ]),
          const SizedBox(height: 4),
          Center(
            child: TextButton(
              key: const Key('logout'),
              onPressed: () async {
                if (await confirm(context, 'Log out?', 'Protection stops on this phone until you log in again. Recordings on this phone are removed.',
                    yes: 'Log out')) {
                  await state.logout();
                }
              },
              child: const Text('Log out', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.redDark)),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

/// A number over a small label (design: Profile summary).
class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(18), border: Border.all(color: AppColors.line)),
        child: Column(children: [
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.red)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
        ]),
      );
}
