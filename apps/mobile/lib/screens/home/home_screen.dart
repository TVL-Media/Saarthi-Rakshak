import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../community/community_screen.dart';
import '../daily/daily_location_screen.dart';
import '../vault/vault_screen.dart';
import '../fakecall/fake_call_screen.dart';
import '../guardians/guardian_requests.dart';
import '../history/history_screen.dart';
import '../journey/journey_on_screen.dart';
import '../journey/start_journey_screen.dart';
import '../notifications/notifications_screen.dart';
import '../setup/safety_setup_screen.dart';
import '../sos/sos_active_screen.dart';
import '../phase3/book_screen.dart';
import '../phase4/child_screens.dart';
import '../phase4/safe_places_screen.dart';
import '../phase4/tools_screen.dart';
import '../phase4/support_screens.dart';
import '../phase5/ai_check_screen.dart';
import '../phase5/family_screens.dart';


/// Home (design frame 5). The design's "Safety score" is left out: Phase 1 has no score.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onOpenTab});
  final void Function(int tab) onOpenTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<SavedPlace> _places = const [];
  bool _locationOn = true;
  bool _batteryOk = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    unawaited(state.checkOpenSos());
    try {
      final places = await state.api.places();
      if (mounted) setState(() => _places = places);
    } catch (_) {}
    final location = await Permission.locationAlways.isGranted;
    final battery = await state.engine.batteryOptimisationOff();
    if (mounted) {
      setState(() {
        _locationOn = location;
        _batteryOk = battery;
      });
    }
    await state.refreshMe();
    await state.refreshGuardians(quiet: true);
  }

  void _startJourney([SavedPlace? place]) {
    final state = AppScope.read(context);
    if (state.engineState.journeyId != null) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => JourneyOnScreen(journeyId: state.engineState.journeyId!)));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => StartJourneyScreen(preset: place)));
  }

  void _open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

  int _banner = 0;
  final _bannerCtl = PageController(viewportFraction: 0.94);

  @override
  void dispose() {
    _bannerCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engineState;
    final accepted = state.guardians.where((g) => g.status == 'accepted').length;
    final active = state.guardians.where((g) => g.status != 'declined').toList();
    final protected = accepted > 0 && _locationOn && _batteryOk;

    final tools = <_Tool>[
      if (state.feature3('bookings'))
        _Tool('Book a Rakshak', 'Ask a verified helper', Icons.shield_outlined, () => _open(const BookScreen())),
      _Tool('Fake call', 'Get a reason to leave', Icons.phone_outlined, () => _open(const FakeCallScreen())),
      if (state.feature4('safe_places'))
        _Tool('Safe places', 'Police and hospitals', Icons.location_on_outlined, () => _open(const SafePlacesScreen())),
      if (state.feature('vault'))
        _Tool('Mere Saboot', 'Keep evidence private', Icons.lock_outline, () => _open(const VaultScreen()),
            key: const Key('home-vault')),
      if (state.feature('community'))
        _Tool('Community', 'Safety reports near you', Icons.flag_outlined, () => _open(const CommunityScreen()),
            key: const Key('home-community')),
      if (state.feature4('ai_safety'))
        _Tool('Message check', 'Spot threats and scams', Icons.sms_outlined, () => _open(const AiCheckScreen())),
      if (state.feature4('child_safety'))
        _Tool('Child safety', 'Set places, see alerts', Icons.sentiment_satisfied_alt_outlined,
            () => _open(const ChildSafetyScreen())),
      if (state.feature4('night_mode'))
        _Tool('Night mode', 'Tools, darker screen', Icons.nightlight_outlined, () => _open(const ToolsScreen())),
      if (state.feature('daily_location'))
        _Tool('My day', state.daily.enabled ? (state.daily.paused ? 'Paused' : 'Full-day location on') : 'Full-day location off',
            Icons.timeline, () => _open(const DailyLocationScreen()),
            key: const Key('home-daily')),
    ];

    final chips = <(String, IconData, VoidCallback?)>[
      ('All', Icons.grid_view_rounded, null),
      if (state.feature4('women_safety')) ('Women', Icons.person_outline, () => _open(const WomenSafetyScreen())),
      if (state.feature4('child_safety')) ('Child', Icons.sentiment_satisfied_alt_outlined, () => _open(const ChildSafetyScreen())),
      if (state.feature4('family_devices') || state.feature4('screen_time') || state.feature4('web_protection'))
        ('Family', Icons.group_outlined, () => _open(const FamilyHubScreen())),
      if (state.feature4('legal_support')) ('Men', Icons.balance, () => _open(const LegalSupportScreen())),
    ];

    final banners = <_BannerData>[
      _BannerData('Travel with a guardian', 'Share your live journey with people you trust.', 'Start journey',
          'assets/images/onb_photo1.jpg', () => _startJourney()),
      _BannerData('Know your route first', 'Compare routes and see safety reports before you leave.', 'Compare routes',
          'assets/images/onb_photo2.jpg', () => _startJourney()),
      _BannerData('Help in one hold', 'Hold SOS for 1 second. Your guardians get your live location.', 'Add guardian',
          'assets/images/onb_photo1.jpg', () => widget.onOpenTab(3)),
    ];

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: [0, 0.22],
          colors: [Color(0xFFFFC9CF), AppColors.cream],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.only(top: 12),
                sliver: SliverToBoxAdapter(
                  child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: Image.asset('assets/images/logo.png', width: 44, height: 44, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: 10),
                  const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Sarthi', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.05, color: AppColors.navy)),
                    Text('Rakshak', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.05, color: AppColors.red)),
                  ]),
                  const Spacer(),
                  Stack(clipBehavior: Clip.none, children: [
                    Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _open(const NotificationsScreen()),
                        child: const Tooltip(
                          message: 'Notifications',
                          child: SizedBox(
                            width: 48,
                            height: 48,
                            child: Icon(Icons.notifications_none_rounded, color: AppColors.ink, size: 26),
                          ),
                        ),
                      ),
                    ),
                    if (state.hasUnreadNotices || state.guardianRequests.isNotEmpty)
                      Positioned(
                        right: 12,
                        top: 11,
                        child: IgnorePointer(
                          child: Container(
                            key: const Key('unread-dot'),
                            width: 9,
                            height: 9,
                            decoration: const BoxDecoration(color: AppColors.red, shape: BoxShape.circle),
                          ),
                        ),
                      ),
                  ]),
                ]),
              ),
                ),
              ),
              // The search bar stays at the top while the page scrolls.
              SliverPersistentHeader(
                pinned: true,
                delegate: _PinnedBar(
                  height: 76,
                  child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Material(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(24),
                    onTap: () => _startJourney(),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
                      child: Row(children: [
                        const Icon(Icons.search, color: Color(0xFF5E6C80), size: 26),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Text('Where are you going?',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 20, color: Color(0xFF6B7788))),
                        ),
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(color: AppColors.redSoft, borderRadius: BorderRadius.circular(16)),
                          child: const Icon(Icons.route_outlined, color: AppColors.red, size: 24),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 24),
                sliver: SliverList(delegate: SliverChildListDelegate([
              const SizedBox(height: 2),
              // Saved places and the categories sit in one row.
              SizedBox(
                height: 52,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    for (final p in _places)
                      Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Material(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => _startJourney(p),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 18),
                              child: Row(children: [
                                Icon(
                                  switch (p.label) { 'home' => Icons.home_outlined, 'work' => Icons.work_outline, _ => Icons.place_outlined },
                                  size: 22,
                                  color: AppColors.red,
                                ),
                                const SizedBox(width: 8),
                                Text(p.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.ink)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    for (var i = 0; i < chips.length; i++)
                      Padding(
                        padding: EdgeInsets.only(right: i == chips.length - 1 ? 0 : 10),
                        child: Material(
                          color: i == 0 ? AppColors.navy : Colors.white,
                          borderRadius: BorderRadius.circular(18),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: chips[i].$3,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 18),
                              child: Row(children: [
                                Icon(chips[i].$2, size: 22, color: i == 0 ? Colors.white : AppColors.ink),
                                const SizedBox(width: 8),
                                Text(chips[i].$1,
                                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: i == 0 ? Colors.white : AppColors.ink)),
                              ]),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (engine.sosId != null && engine.sosId == state.stoppingSosId)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _Banner(
                    color: AppColors.green,
                    icon: Icons.verified_user_outlined,
                    text: 'Stopping your SOS…',
                    // Still opens the SOS, so "I’m safe" can be tapped again if the phone did not stop it.
                    onTap: () => _open(SosActiveScreen(sosId: engine.sosId!)),
                  ),
                )
              else if (engine.sosId != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _Banner(
                    color: AppColors.red,
                    icon: Icons.sos,
                    text: 'SOS is active. Tap to open.',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SosActiveScreen(sosId: engine.sosId!))),
                  ),
                ),
              if (engine.sosId == null && state.openSos != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _Banner(
                    color: AppColors.red,
                    icon: Icons.sos,
                    text: 'An earlier SOS is still active. Tap to stop it.',
                    onTap: () => _open(HistoryDetailScreen(item: HistoryItem.ofSos(state.openSos!))),
                  ),
                ),
              if (engine.journeyId != null && engine.sosId == null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _Banner(
                    color: AppColors.green,
                    icon: Icons.navigation,
                    text: 'Journey on. Tap to open.',
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => JourneyOnScreen(journeyId: engine.journeyId!))),
                  ),
                ),
              const Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: GuardianRequests()),
              SizedBox(
                height: 240,
                child: PageView.builder(
                  controller: _bannerCtl,
                  itemCount: banners.length,
                  onPageChanged: (v) => setState(() => _banner = v),
                  itemBuilder: (_, i) => _BannerCard(data: banners[i]),
                ),
              ),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 0; i < banners.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _banner ? 28 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _banner ? AppColors.red : const Color(0xFFD5D9DF),
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ]),
              const SizedBox(height: 18),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: AppCard(
                  onTap: protected
                      ? () => widget.onOpenTab(3)
                      : () async {
                          await Navigator.push(context, MaterialPageRoute(builder: (_) => const SafetySetupScreen()));
                          _load();
                        },
                  padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
                  child: Row(children: [
                    IconTile(
                      protected ? Icons.verified_user_outlined : Icons.gpp_maybe_outlined,
                      color: protected ? AppColors.green : AppColors.amber,
                      background: protected ? AppColors.greenSoft : AppColors.amberSoft,
                      size: 58,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(protected ? 'You are protected' : 'Finish safety setup',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          protected
                              ? '$accepted ${accepted == 1 ? 'guardian' : 'guardians'} will get your SOS'
                              : (accepted == 0 ? 'No guardian has accepted yet' : 'Tap to see what is missing'),
                          style: const TextStyle(fontSize: 16, color: AppColors.muted),
                        ),
                      ]),
                    ),
                    const Icon(Icons.chevron_right, size: 28, color: AppColors.ink),
                  ]),
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 30, 20, 14),
                child: Text('Safety tools', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: LayoutBuilder(builder: (context, box) {
                  final w = (box.maxWidth - 12) / 2;
                  return Wrap(spacing: 12, runSpacing: 12, children: [
                    for (final t in tools) SizedBox(width: w, child: _ToolCard(t)),
                  ]);
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 30, 20, 14),
                child: Row(children: [
                  const Expanded(
                    child: Text('Your guardians', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                  ),
                  GestureDetector(
                    onTap: () => widget.onOpenTab(3),
                    child: const Text('See all', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.redDark)),
                  ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: AppCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                    for (final g in active.take(3))
                      GestureDetector(
                        onTap: () => widget.onOpenTab(3),
                        child: Column(children: [
                          Initials(g.name, size: 58),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 70,
                            child: Text(g.name.split(' ').first,
                                maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
                          ),
                        ]),
                      ),
                    GestureDetector(
                      key: const Key('home-add-guardian'),
                      onTap: () => widget.onOpenTab(3),
                      child: Column(children: [
                        Container(
                          width: 58,
                          height: 58,
                          decoration: const BoxDecoration(color: AppColors.redSoft, shape: BoxShape.circle),
                          child: const Icon(Icons.add, color: AppColors.red, size: 28),
                        ),
                        const SizedBox(height: 6),
                        const Text('Add', style: TextStyle(fontSize: 16)),
                      ]),
                    ),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
            ])),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tool {
  const _Tool(this.title, this.text, this.icon, this.onTap, {this.key});
  final String title;
  final String text;
  final IconData icon;
  final VoidCallback onTap;
  final Key? key;
}

class _ToolCard extends StatelessWidget {
  const _ToolCard(this.tool);
  final _Tool tool;

  @override
  Widget build(BuildContext context) => AppCard(
        key: tool.key,
        onTap: tool.onTap,
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 18),
        child: SizedBox(
          height: 124,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(tool.icon, size: 58),
            const Spacer(),
            Text(tool.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 19)),
            const SizedBox(height: 2),
            Text(tool.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 15, height: 1.2)),
          ]),
        ),
      );
}

class _BannerData {
  const _BannerData(this.title, this.text, this.button, this.photo, this.onTap);
  final String title;
  final String text;
  final String button;
  final String photo;
  final VoidCallback onTap;
}

/// The dark photo banner (design: "Travel with a guardian").
class _BannerCard extends StatelessWidget {
  const _BannerCard({required this.data});
  final _BannerData data;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(30),
          child: Stack(fit: StackFit.expand, children: [
            Container(color: AppColors.navyDeep),
            Positioned(
              right: -30,
              top: 0,
              bottom: 0,
              width: 260,
              child: Image.asset(data.photo, fit: BoxFit.cover, alignment: const Alignment(0.1, -0.55)),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                  stops: [0.0, 0.5, 0.85],
                  colors: [Color(0xFF07121F), Color(0xE607121F), Color(0x1A07121F)],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: const Text('हर सफर में, एक रक्षक', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: 190,
                  child: Text(data.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700, height: 1.08, letterSpacing: -0.5)),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 200,
                  child: Text(data.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 15, height: 1.3)),
                ),
                const Spacer(),
                Material(
                  color: AppColors.red,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: data.onTap,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(data.button, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward, color: Colors.white, size: 20),
                      ]),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.color, required this.icon, required this.text, required this.onTap});
  final Color color;
  final IconData icon;
  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Icon(icon, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))),
              const Icon(Icons.chevron_right, color: Colors.white),
            ]),
          ),
        ),
      );
}


/// Keeps its child (the search bar) pinned under the status bar; gets a soft background and
/// shadow only once content scrolls under it.
class _PinnedBar extends SliverPersistentHeaderDelegate {
  _PinnedBar({required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => Container(
        decoration: BoxDecoration(
          color: overlapsContent ? AppColors.cream : Colors.transparent,
          boxShadow: overlapsContent ? const [BoxShadow(color: Color(0x14000000), blurRadius: 10, offset: Offset(0, 4))] : null,
        ),
        alignment: Alignment.center,
        child: child,
      );

  @override
  bool shouldRebuild(covariant _PinnedBar old) => old.child != child || old.height != height;
}
