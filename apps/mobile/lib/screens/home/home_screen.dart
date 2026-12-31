import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../community/community_screen.dart';
import '../community/rakshak_screen.dart';
import '../help/guides.dart';
import '../help/help_screen.dart';
import '../daily/daily_location_screen.dart';
import '../vault/vault_screen.dart';
import '../fakecall/fake_call_screen.dart';
import '../guardians/guardian_requests.dart';
import '../history/history_screen.dart';
import '../journey/journey_on_screen.dart';
import 'following_card.dart';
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
  SavedPlace? _picked; // saved place chosen in the "Where are you going?" card
  bool _locationOn = true;
  bool _batteryOk = true;
  bool _notifOk = true;
  bool _smsOk = true;
  bool _micOk = true;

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
    final notif = await Permission.notification.isGranted;
    final sms = await Permission.sms.isGranted;
    final mic = await Permission.microphone.isGranted;
    if (mounted) {
      setState(() {
        _locationOn = location;
        _batteryOk = battery;
        _notifOk = notif;
        _smsOk = sms;
        _micOk = mic;
      });
    }
    await state.refreshMe();
    await state.refreshGuardians(quiet: true);
  }

  void _startJourney([SavedPlace? place, String? mode]) {
    final state = AppScope.read(context);
    if (state.engineState.journeyId != null) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => JourneyOnScreen(journeyId: state.engineState.journeyId!)));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => StartJourneyScreen(preset: place, initialMode: mode)));
  }

  /// The mic on the search bar: say where you want to go.
  Future<void> _speak() async {
    final state = AppScope.read(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final said = await state.engine.listen();
      if (!mounted || said == null || said.trim().isEmpty) return;
      if (state.engineState.journeyId != null) return _startJourney();
      unawaited(Navigator.push(context, MaterialPageRoute(builder: (_) => StartJourneyScreen(initialQuery: said))));
    } catch (_) {
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Voice input is not available on this phone. Type the place instead.')));
      // Still useful: the search opens, ready to type.
      _startJourney();
    }
  }

  void _open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));


  int _banner = 0;
  final _bannerCtl = PageController(viewportFraction: 0.92);

  @override
  void dispose() {
    _bannerCtl.dispose();
    super.dispose();
  }

  Future<void> _call(String phone) => launchUrl(Uri(scheme: 'tel', path: phone));

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engineState;
    final accepted = state.guardians.where((g) => g.status == 'accepted').length;
    final active = state.guardians.where((g) => g.status != 'declined').toList();
    final checks = <bool>[accepted > 0, _locationOn, _notifOk, _smsOk, _batteryOk, _micOk];
    final done = checks.where((c) => c).length;
    final protected = done == checks.length;
    final name = state.me?.firstName ?? '';

    // Photo-led categories ("Stay safe, wherever you are"). Each opens its own page (QA bug: they all
    // opened Journey, which shows the running journey when one is on). A travel page offers a journey
    // of that kind, or "Open your journey" while one is running.
    void topic(String guideId, {String? mode, String? journeyLabel}) {
      final running = state.engineState.journeyId != null;
      _open(GuideScreen(
        guideById(guideId),
        action: journeyLabel == null
            ? null
            : GuideAction(running ? 'Open your journey' : journeyLabel, Icons.route_outlined, () => _startJourney(null, mode)),
      ));
    }
    final tools = <_Tool>[
      _Tool('Fake call', Icons.phone_in_talk_outlined, () => _open(const FakeCallScreen())),
      if (state.feature4('night_mode')) _Tool('Night mode', Icons.nightlight_outlined, () => _open(const ToolsScreen())),
      if (state.feature('vault')) _Tool('Mere Saboot', Icons.folder_open_outlined, () => _open(const VaultScreen()), key: const Key('home-vault')),
      if (state.feature4('legal_support')) _Tool('Legal help', Icons.balance, () => _open(const LegalSupportScreen())),
      if (state.feature4('women_safety')) _Tool('Women', Icons.favorite_border, () => _open(const WomenSafetyScreen())),
      if (state.feature4('child_safety')) _Tool('Children', Icons.sentiment_satisfied_alt_outlined, () => _open(const ChildSafetyScreen())),
      if (state.feature('community')) _Tool('Community', Icons.campaign_outlined, () => _open(const CommunityScreen()), key: const Key('home-community')),
      if (state.feature4('ai_safety')) _Tool('Message check', Icons.sms_outlined, () => _open(const AiCheckScreen())),
      if (state.feature4('family_devices') || state.feature4('screen_time') || state.feature4('web_protection'))
        _Tool('Family', Icons.group_outlined, () => _open(const FamilyHubScreen())),
      if (state.feature('daily_location'))
        _Tool(state.daily.enabled ? (state.daily.paused ? 'My day: paused' : 'My day: on') : 'My day', Icons.timeline,
            () => _open(const DailyLocationScreen()),
            key: const Key('home-daily')),
      if (state.feature4('night_mode') || state.feature4('safe_places')) _Tool('All tools', Icons.grid_view_rounded, () => _open(const ToolsScreen())),
    ];

    final heroes = <_Hero>[
      _Hero(
        photo: 'assets/photos/circle.jpg',
        chip: 'Protection $done of ${checks.length}',
        chipDot: protected ? AppColors.green : const Color(0xFFFFB020),
        title: accepted == 0
            ? 'Add a guardian so someone gets your SOS'
            : accepted == 1
                ? '1 guardian is looking out for you'
                : '$accepted guardians are looking out for you',
        pills: [
          _Pill(Icons.sms_outlined, 'SMS backup ${_smsOk ? 'on' : 'off'}'),
          _Pill(Icons.my_location, 'Location ${_locationOn ? 'on' : 'off'}'),
        ],
        onTap: protected ? () => widget.onOpenTab(3) : () => _open(const SafetySetupScreen()),
      ),
      _Hero(
        photo: 'assets/photos/journey.jpg',
        title: 'Travel with a guardian',
        text: 'Share your live journey with guardians.',
        button: 'Start journey',
        onTap: () => _startJourney(),
      ),
      _Hero(
        photo: 'assets/photos/bench.jpg',
        title: 'Help in one hold',
        text: 'Your guardians get your live location.',
        button: 'Add guardian',
        onTap: () => widget.onOpenTab(3),
      ),
    ];

    Widget section(String title, {String? sub, String? action, VoidCallback? onAction}) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.3, height: 1.2)),
                if (sub != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub, style: const TextStyle(fontSize: 13.5, color: AppColors.muted))),
              ]),
            ),
            if (action != null)
              GestureDetector(
                onTap: onAction,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text('$action  ›', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.red)),
                ),
              ),
          ]),
        );

    // A white strip behind the clock and battery, dark icons on it; the red part starts below.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: ColoredBox(
      color: AppColors.cream,
      child: Column(children: [
      Container(height: MediaQuery.paddingOf(context).top, color: Colors.white),
      Expanded(child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Red top: who you are, search, and Ask Sarthi.
            SliverToBoxAdapter(
              child: Container(
                color: AppColors.red,
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.location_on_outlined, color: Colors.white, size: 26),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(name.isEmpty ? 'Sarthi Rakshak' : 'Hi, $name',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700, height: 1.15)),
                        const Text('हर सफर में, एक रक्षक', style: TextStyle(color: Color(0xE6FFFFFF), fontSize: 12.5, height: 1.3)),
                      ]),
                    ),
                    Stack(clipBehavior: Clip.none, children: [
                      Tooltip(
                        message: 'Notifications',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _open(const NotificationsScreen()),
                          child: const SizedBox(width: 44, height: 44, child: Icon(Icons.notifications_none_rounded, color: Colors.white, size: 27)),
                        ),
                      ),
                      if (state.hasUnreadNotices || state.guardianRequests.isNotEmpty)
                        Positioned(
                          right: 11,
                          top: 10,
                          child: IgnorePointer(
                            child: Container(
                              key: const Key('unread-dot'),
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(color: const Color(0xFFFFD27A), shape: BoxShape.circle, border: Border.all(color: AppColors.red, width: 1.5)),
                            ),
                          ),
                        ),
                    ]),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => widget.onOpenTab(4),
                      child: Container(
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
                        child: state.localPhoto != null
                            ? CircleAvatar(radius: 20, backgroundImage: MemoryImage(state.localPhoto!))
                            : Initials(state.me?.name ?? '', size: 40),
                      ),
                    ),
                  ]),
                ]),
              ),
            ),
            // The search bar stays at the top while the page scrolls.
            SliverPersistentHeader(
              pinned: true,
              delegate: _PinnedBar(
                height: 86,
                child: Container(
                  decoration: const BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.vertical(bottom: Radius.circular(26))),
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                  child: Column(children: [
                  Row(children: [
                    Expanded(
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(18),
                        child: SizedBox(
                          height: 54,
                          child: Row(children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                                onTap: () => state.feature4('safe_places') ? _open(const SafePlacesScreen()) : _startJourney(),
                                child: const Padding(
                                  padding: EdgeInsets.only(left: 14),
                                  child: Row(children: [
                                    Icon(Icons.search, color: AppColors.red, size: 25),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text('Search places, help',
                                          maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, color: Color(0xFF6B7788))),
                                    ),
                                  ]),
                                ),
                              ),
                            ),
                            // Say a place: the phone's own voice input, then Journey opens with it searched.
                            InkWell(
                              key: const Key('home-mic'),
                              borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
                              onTap: _speak,
                              child: const SizedBox(width: 52, height: 54, child: Icon(Icons.mic_none, color: AppColors.red, size: 24)),
                            ),
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Material(
                      color: AppColors.redDark,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        key: const Key('home-ask-sarthi'),
                        borderRadius: BorderRadius.circular(18),
                        onTap: () => _open(const HelpChatScreen()),
                        child: const SizedBox(
                          width: 78,
                          height: 54,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(Icons.chat_bubble_outline, color: Colors.white, size: 20),
                              SizedBox(height: 2),
                              Text('Ask Sarthi', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ]),
                  ]),
                ),
              ),
            ),
            SliverList(
              delegate: SliverChildListDelegate([
                const SizedBox(height: 16),
                if (engine.sosId != null && engine.sosId == state.stoppingSosId)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: _Banner(
                      color: AppColors.green,
                      icon: Icons.verified_user_outlined,
                      text: 'Stopping your SOS…',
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
                const Padding(padding: EdgeInsets.symmetric(horizontal: 20), child: GuardianRequests()),
                SizedBox(
                  height: 210,
                  child: PageView.builder(
                    controller: _bannerCtl,
                    itemCount: heroes.length,
                    onPageChanged: (v) => setState(() => _banner = v),
                    itemBuilder: (_, i) => _HeroCard(heroes[i]),
                  ),
                ),
                const SizedBox(height: 12),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < heroes.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == _banner ? 26 : 8,
                      height: 8,
                      decoration: BoxDecoration(color: i == _banner ? AppColors.red : const Color(0xFFD5D9DF), borderRadius: BorderRadius.circular(4)),
                    ),
                ]),

                // A guardian: the live maps they can open again (journey or SOS shared with them).
                const FollowingCard(),

                // Your Safety Circle: the real guardians.
                section('Your Safety Circle',
                    sub: accepted == 0
                        ? 'Nobody gets your SOS yet'
                        : accepted == 1
                            ? 'One person gets your SOS'
                            : '$accepted people get your SOS',
                    action: 'Manage',
                    onAction: () => widget.onOpenTab(3)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: AppCard(
                    padding: EdgeInsets.zero,
                    child: Column(children: [
                      for (final g in active.take(3)) ...[
                        InkWell(
                          onTap: () => widget.onOpenTab(3),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(children: [
                              Initials(g.name, size: 50),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                                  Text(
                                    g.status == 'accepted' ? (g.relation ?? 'Guardian') : 'Invited, not accepted yet',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, color: g.status == 'accepted' ? AppColors.green : AppColors.muted, fontWeight: FontWeight.w500),
                                  ),
                                ]),
                              ),
                              if (g.status == 'accepted' && (g.phone ?? '').isNotEmpty)
                                InkWell(
                                  customBorder: const CircleBorder(),
                                  onTap: () => _call(g.phone!),
                                  child: Container(
                                    width: 44,
                                    height: 44,
                                    decoration: const BoxDecoration(color: AppColors.greenSoft, shape: BoxShape.circle),
                                    child: const Icon(Icons.phone_outlined, color: AppColors.green, size: 22),
                                  ),
                                ),
                            ]),
                          ),
                        ),
                        const Divider(height: 1, thickness: 1, color: AppColors.line),
                      ],
                      InkWell(
                        key: const Key('home-add-guardian'),
                        onTap: () => widget.onOpenTab(3),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Icon(Icons.add, color: AppColors.red, size: 22),
                            SizedBox(width: 6),
                            Text('Add a guardian', style: TextStyle(color: AppColors.red, fontSize: 15, fontWeight: FontWeight.w700)),
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ),

                section('Stay safe, wherever you are'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(children: [
                    SizedBox(
                      height: 232,
                      child: Row(children: [
                        Expanded(
                          flex: 6,
                          child: _PhotoTile('assets/photos/night.jpg', 'Night safety', sub: 'Night mode and lit routes', big: true,
                              onTap: () => state.feature4('night_mode')
                                  ? _open(const ToolsScreen())
                                  : topic('night', journeyLabel: 'Start a journey')),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 4,
                          child: Column(children: [
                            Expanded(
                                child: _PhotoTile('assets/photos/metro.jpg', 'Travel',
                                    onTap: () => topic('travel', mode: 'bus', journeyLabel: 'Start a public transport journey'))),
                            const SizedBox(height: 10),
                            Expanded(
                                child: _PhotoTile('assets/photos/taxi.jpg', 'Cabs',
                                    onTap: () => topic('cab', mode: 'cab', journeyLabel: 'Start a cab journey'))),
                          ]),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 108,
                      child: Row(children: [
                        Expanded(
                            child: _PhotoTile('assets/photos/walk.jpg', 'Walking alone',
                                onTap: () => topic('walk', mode: 'walk', journeyLabel: 'Start a walking journey'))),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _PhotoTile('assets/photos/cafe.jpg', 'Safe places',
                              onTap: () => state.feature4('safe_places') ? _open(const SafePlacesScreen()) : topic('safe_places')),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: _PhotoTile('assets/photos/ambulance.jpg', 'Emergency', onTap: () => topic('emergency'))),
                      ]),
                    ),
                  ]),
                ),

                // Set-up card: only real checks.
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Material(
                    color: protected ? AppColors.greenSoft : AppColors.amberSoft,
                    borderRadius: BorderRadius.circular(22),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: protected
                          ? () => widget.onOpenTab(3)
                          : () async {
                              await Navigator.push(context, MaterialPageRoute(builder: (_) => const SafetySetupScreen()));
                              _load();
                            },
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(children: [
                          SizedBox(
                            width: 48,
                            height: 48,
                            child: Stack(alignment: Alignment.center, children: [
                              CircularProgressIndicator(
                                value: done / checks.length,
                                strokeWidth: 4.5,
                                color: protected ? AppColors.green : const Color(0xFFB86E00),
                                backgroundColor: Colors.white.withValues(alpha: 0.7),
                              ),
                              Text('$done/${checks.length}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                            ]),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(protected ? 'You are protected' : 'Your SOS isn’t fully ready',
                                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, height: 1.2)),
                              const SizedBox(height: 2),
                              Text(
                                protected
                                    ? '$accepted ${accepted == 1 ? 'guardian' : 'guardians'} will get your SOS'
                                    : (accepted == 0 ? 'No guardian has accepted yet.' : !_smsOk ? 'SMS backup is off. Android may close the app.' : 'Tap to see what is missing.'),
                                style: const TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.3),
                              ),
                            ]),
                          ),
                          if (!protected)
                            Container(
                              margin: const EdgeInsets.only(left: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(color: AppColors.navy, borderRadius: BorderRadius.circular(12)),
                              child: const Text('Fix', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13.5)),
                            ),
                        ]),
                      ),
                    ),
                  ),
                ),

                // Where are you going?
                section('Where are you going?'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: AppCard(
                    padding: const EdgeInsets.all(12),
                    child: Column(children: [
                      Material(
                        color: AppColors.cream,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _startJourney(_picked),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                            child: Row(children: [
                              const Icon(Icons.location_on_outlined, color: AppColors.red, size: 23),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(_picked?.name ?? 'Enter a destination',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: _picked != null ? FontWeight.w600 : FontWeight.w400,
                                        color: _picked != null ? AppColors.ink : const Color(0xFF6B7788))),
                              ),
                              if (_picked != null)
                                IconButton(
                                  key: const Key('clear-destination'),
                                  visualDensity: VisualDensity.compact,
                                  icon: const Icon(Icons.close, size: 20, color: AppColors.muted),
                                  onPressed: () => setState(() => _picked = null),
                                ),
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.circular(13)),
                                child: const Icon(Icons.arrow_forward, color: Colors.white, size: 22),
                              ),
                            ]),
                          ),
                        ),
                      ),
                      if (_places.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          height: 46,
                          child: ListView(scrollDirection: Axis.horizontal, children: [
                            for (final p in _places)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Material(
                                  color: _picked?.id == p.id ? AppColors.redSoft : Colors.white,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                      side: BorderSide(color: _picked?.id == p.id ? AppColors.red : AppColors.line)),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => setState(() => _picked = _picked?.id == p.id ? null : p),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      child: Row(children: [
                                        Icon(switch (p.label) { 'home' => Icons.home_outlined, 'work' => Icons.business_outlined, _ => Icons.star_outline },
                                            size: 20, color: AppColors.ink),
                                        const SizedBox(width: 8),
                                        Text(p.name, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                                      ]),
                                    ),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                      ],
                    ]),
                  ),
                ),

                if (state.feature3('bookings')) ...[
                  section('Someone to walk with you', sub: 'Verified and background checked'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Column(children: [
                      AppCard(
                        onTap: () => _open(const BookScreen()),
                        padding: const EdgeInsets.all(14),
                        child: const Row(children: [
                          IconTile(Icons.shield_outlined, size: 48),
                          SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('Book a Rakshak', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                              Text('Ask a verified helper to walk with you', style: TextStyle(fontSize: 14, color: AppColors.muted)),
                            ]),
                          ),
                          Icon(Icons.chevron_right, color: AppColors.ink),
                        ]),
                      ),
                      const SizedBox(height: 10),
                      AppCard(
                        onTap: () => _open(const RakshakScreen()),
                        padding: const EdgeInsets.all(14),
                        child: const Row(children: [
                          IconTile(Icons.volunteer_activism_outlined, size: 48),
                          SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('Help someone get home', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                              Text('Become a Rakshak', style: TextStyle(fontSize: 14, color: AppColors.muted)),
                            ]),
                          ),
                          Icon(Icons.chevron_right, color: AppColors.ink),
                        ]),
                      ),
                    ]),
                  ),
                ],

                if (state.feature4('safe_places')) ...[
                  section('Help near you', action: 'See all', onAction: () => _open(const SafePlacesScreen())),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SizedBox(
                      height: 128,
                      child: Row(children: [
                        Expanded(child: _PhotoTile('assets/photos/police.jpg', 'Police stations', onTap: () => _open(const SafePlacesScreen()))),
                        const SizedBox(width: 10),
                        Expanded(child: _PhotoTile('assets/photos/hospital.jpg', 'Hospitals', onTap: () => _open(const SafePlacesScreen()))),
                      ]),
                    ),
                  ),
                ],

                section('Quick tools'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: LayoutBuilder(builder: (context, box) {
                    final w = box.maxWidth / 4;
                    return Wrap(runSpacing: 14, children: [
                      for (final t in tools) SizedBox(width: w, child: _ToolItem(t)),
                    ]);
                  }),
                ),

                section('Two minutes that help', action: 'All guides', onAction: () => _open(const GuidesScreen())),
                SizedBox(
                  height: 190,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: [
                      for (final g in guides) _GuideCard(g.photo, g.title, g.meta, () => _open(GuideScreen(g))),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 36, 24, 28),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('हर सफर में,\nएक रक्षक',
                        style: TextStyle(fontSize: 28, height: 1.15, fontWeight: FontWeight.w700, color: AppColors.red)),
                    const SizedBox(height: 14),
                    const Text(
                      'Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.',
                      style: TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.4),
                    ),
                  ]),
                ),
              ]),
            ),
          ],
        ),
      )),
      ]),
      ),
    );
  }
}

class _Tool {
  const _Tool(this.title, this.icon, this.onTap, {this.key});
  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final Key? key;
}

/// A quick tool: a plain icon over a short label (design: "Quick tools").
class _ToolItem extends StatelessWidget {
  const _ToolItem(this.tool);
  final _Tool tool;

  @override
  Widget build(BuildContext context) => InkWell(
        key: tool.key,
        onTap: tool.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            Icon(tool.icon, size: 30, color: AppColors.navy),
            const SizedBox(height: 8),
            Text(tool.title, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, height: 1.2, fontWeight: FontWeight.w500)),
          ]),
        ),
      );
}

/// A photo with a dark fade and a label at the bottom (design: "Stay safe" tiles, Help near you).
class _PhotoTile extends StatelessWidget {
  const _PhotoTile(this.photo, this.title, {this.sub, this.big = false, required this.onTap});
  final String photo;
  final String title;
  final String? sub;
  final bool big;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(big ? 24 : 18),
        child: Stack(fit: StackFit.expand, children: [
          Image.asset(photo, fit: BoxFit.cover),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.5, 1], colors: [Color(0x00000000), Color(0xB3000000)]),
            ),
          ),
          Positioned(
            left: 12,
            right: 10,
            bottom: 10,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: big ? 20 : 13, height: 1.15, letterSpacing: big ? -0.3 : 0)),
              if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 12.5, height: 1.25))),
            ]),
          ),
          Material(type: MaterialType.transparency, child: InkWell(onTap: onTap)),
        ]),
      );
}

class _GuideCard extends StatelessWidget {
  const _GuideCard(this.photo, this.title, this.meta, this.onTap);
  final String photo;
  final String title;
  final String meta;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 12),
        child: SizedBox(
          width: 250,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(fit: StackFit.expand, children: [
              Image.asset(photo, fit: BoxFit.cover),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.45, 1], colors: [Color(0x00000000), Color(0xC0000000)]),
                ),
              ),
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(10)),
                    child: Text(meta, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(height: 8),
                  Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700, height: 1.15)),
                ]),
              ),
              Material(type: MaterialType.transparency, child: InkWell(onTap: onTap)),
            ]),
          ),
        ),
      );
}

class _Pill {
  const _Pill(this.icon, this.text);
  final IconData icon;
  final String text;
}

class _Hero {
  const _Hero({required this.photo, required this.title, this.text, this.button, this.chip, this.chipDot, this.pills = const [], required this.onTap});
  final String photo;
  final String title;
  final String? text;
  final String? button;
  final String? chip;
  final Color? chipDot;
  final List<_Pill> pills;
  final VoidCallback onTap;
}

/// The big photo card at the top of Home (design: protection status, "Travel with a guardian").
class _HeroCard extends StatelessWidget {
  const _HeroCard(this.data);
  final _Hero data;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: Stack(fit: StackFit.expand, children: [
            Image.asset(data.photo, fit: BoxFit.cover, alignment: const Alignment(0, -0.6)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.45, 1], colors: [Color(0x00000000), Color(0xCC000000)]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (data.chip != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(width: 9, height: 9, decoration: BoxDecoration(color: data.chipDot, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Text(data.chip!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                const Spacer(),
                Text(data.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700, height: 1.12, letterSpacing: -0.3)),
                if (data.text != null) ...[
                  const SizedBox(height: 4),
                  Text(data.text!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 13, height: 1.3)),
                ],
                const SizedBox(height: 10),
                if (data.pills.isNotEmpty)
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final p in data.pills)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(18), border: Border.all(color: Colors.white.withValues(alpha: 0.5))),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(p.icon, size: 15, color: Colors.white),
                          const SizedBox(width: 6),
                          Text(p.text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                        ]),
                      ),
                  ])
                else if (data.button != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Material(
                      color: AppColors.red,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: data.onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(data.button!, style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward, color: Colors.white, size: 18),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
            if (data.pills.isNotEmpty) Material(type: MaterialType.transparency, child: InkWell(onTap: data.onTap)),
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

/// Keeps its child (the red search bar) pinned under the status bar while the page scrolls.
class _PinnedBar extends SliverPersistentHeaderDelegate {
  _PinnedBar({required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => SizedBox(height: height, child: child);

  @override
  bool shouldRebuild(covariant _PinnedBar old) => old.child != child || old.height != height;
}
