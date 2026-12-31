import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'screens/auth/consent_screen.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/profile_screen.dart';
import 'screens/fakecall/fake_call_screen.dart';
import 'screens/guardians/guardians_screen.dart';
import 'screens/home/shell.dart';
import 'screens/journey/checkin_screen.dart';
import 'screens/notifications/notifications_screen.dart';
import 'screens/onboarding/welcome_screen.dart';
import 'screens/setup/safety_setup_screen.dart';
import 'screens/vault/share_import_screen.dart';
import 'state/app_state.dart';
import 'theme.dart';
import 'widgets/journey_bar.dart';
import 'widgets/phone_text.dart';

/// A push while the app is closed: a guardian alert is kept, so its live map can be opened again
/// from Home later (also when the notification was swiped away).
@pragma('vm:entry-point')
Future<void> keepBackgroundPush(RemoteMessage m) async {
  final title = m.notification?.title;
  if (title == null || m.data['type'] != 'guardian_alert') return;
  await AppState.queueNotice(title, m.notification?.body, type: 'guardian_alert', at: m.sentTime);
}

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // Keep the phone's own start screen (the logo) up until the app knows which screen to open,
  // so there is no second "logo and spinner" screen in between.
  binding.deferFirstFrame();
  if (AppConfig.firebaseConfigured) {
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: AppConfig.firebaseApiKey,
          appId: AppConfig.firebaseAppId,
          messagingSenderId: AppConfig.firebaseSenderId,
          projectId: AppConfig.firebaseProjectId,
        ),
      ).timeout(const Duration(seconds: 8)); // never hold the first screen back (old Play services)
      FirebaseMessaging.onBackgroundMessage(keepBackgroundPush);
    } catch (e) {
      debugPrint('Firebase not started: $e');
    }
  }
  final state = AppState();
  runApp(SarthiApp(state: state));
  unawaited(state.start());
  showFirstScreenWhenReady(state, binding.allowFirstFrame);
}

/// Lets the app draw once start-up has chosen a screen. If that takes longer than [wait] (slow
/// phone or server), the app draws anyway and shows the logo with a spinner, never a frozen logo.
void showFirstScreenWhenReady(AppState state, VoidCallback allowFirstFrame,
    {Duration wait = const Duration(seconds: 3)}) {
  var shown = false;
  late final VoidCallback onChange;
  void show() {
    if (shown) return;
    shown = true;
    state.removeListener(onChange);
    allowFirstFrame();
  }

  onChange = () {
    if (state.stage != Stage.loading) show();
  };
  state.addListener(onChange);
  Timer(wait, show);
  onChange();
}

final navigatorKey = GlobalKey<NavigatorState>();

class SarthiApp extends StatelessWidget {
  const SarthiApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: state,
      child: MaterialApp(
        title: 'Sarthi Rakshak',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        navigatorKey: navigatorKey,
        // Text sized for a phone (see PhoneTextScaler). Big system font sizes must not break the
        // layout: text may grow a little, not a lot.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: PhoneTextScaler(MediaQuery.textScalerOf(context).clamp(minScaleFactor: 0.9, maxScaleFactor: 1.0).scale(1.0))),
          // The SOS / journey bar at the top of every page while one is running.
          child: ActivityBar(child: child!),
        ),
        home: const _Root(),
      ),
    );
  }
}

/// Shows the screen for the current stage, and opens the SOS countdown or check-in on request
/// (from the widget, quick tile, a notification or the engine).
class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  StreamSubscription<RemoteMessage>? _push;
  StreamSubscription<RemoteMessage>? _opened;
  Route<void>? _checkinRoute;
  String? _checkinId;
  late final AppState _state = AppScope.read(context);
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    final state = _state;
    // Back in the app: a guardian request may have come (or been answered by its link) meanwhile.
    _lifecycle = AppLifecycleListener(onResume: () {
      state.refreshGuardianRequests().ignore();
      state.takePendingNotices().ignore(); // guardian alerts that came while the app was away
      state.retrySettingsIfMissing(); // SOS settings that could not be loaded at login
    });
    state.launchAction.addListener(_onLaunch);
    state.checkinAlert.addListener(_onCheckin);
    if (firebaseReady) {
      FirebaseMessaging.instance.requestPermission().ignore();
      _push = FirebaseMessaging.onMessage.listen(_onPush);
      // A notification tapped while the app was in the background: keep it in the bell's list.
      _opened = FirebaseMessaging.onMessageOpenedApp.listen(_onOpened);
      // A notification tapped while the app was closed (it started the app).
      FirebaseMessaging.instance.getInitialMessage().then((m) {
        if (m != null && mounted) _onOpened(m);
      }).ignore();
    }
  }

  void _onOpened(RemoteMessage m) {
    _keepNotice(m);
    // A guardian alert (we are someone's guardian): open its invite or live-map link.
    final link = guardianAlertLink(m.data);
    if (link != null) {
      launchUrl(link, mode: LaunchMode.externalApplication).ignore();
      return;
    }
    _openNoticePage(m.data['type'] as String?);
  }

  @override
  void dispose() {
    final state = _state;
    state.launchAction.removeListener(_onLaunch);
    state.checkinAlert.removeListener(_onCheckin);
    _lifecycle.dispose();
    _push?.cancel();
    _opened?.cancel();
    super.dispose();
  }

  void _onLaunch() {
    final state = AppScope.read(context);
    final action = state.launchAction.value;
    if (action == null || state.stage != Stage.home) return;
    state.launchAction.value = null;
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return;
    switch (action['action']) {
      case 'sos':
        openSos(
          ctx,
          trigger: (action['trigger'] as String?) ?? 'widget',
          quiet: action['quiet'] == null ? null : action['quiet'] == 'true',
          seconds: int.tryParse('${action['seconds'] ?? ''}'),
          heightM: action['heightM'] as String?,
        );
      case 'share':
        // Android Share → Sarthi Rakshak: save the files to the vault.
        Navigator.of(ctx).push(MaterialPageRoute(
          builder: (_) => ShareImportScreen(
            files: ((action['files'] as List?) ?? const [])
                .map((f) => SharedFile.fromMap(f as Map))
                .toList(),
          ),
        ));
      case 'checkin':
        state.checkinAlert.value = action;
      case 'fakecall':
        // A scheduled fake call came due (app on screen, or its call notification was tapped).
        openFakeCall(ctx, (action['caller'] as String?) ?? 'Mom', answered: action['answered'] == 'true');
    }
  }

  void _onCheckin() {
    final a = AppScope.read(context).checkinAlert.value;
    if (a == null) return;
    final id = a['checkinId'] as String?;
    final nav = navigatorKey.currentState!;
    final open = _checkinRoute;
    if (open != null) {
      if (id == null || id == _checkinId) return; // already on screen
      // A real check-in never waits behind a preview or an older one.
      nav.removeRoute(open);
    }
    final route = MaterialPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => CheckinScreen(
            checkinId: a['checkinId'] as String?,
            reason: (a['reason'] as String?) ?? 'stopped',
            journeyId: a['journeyId'] as String?,
            preview: (a['preview'] as bool?) ?? false,
          ),
        );
    _checkinRoute = route;
    _checkinId = id;
    nav.push(route).whenComplete(() {
      if (_checkinRoute == route) _checkinRoute = null;
    });
  }

  /// Push while the app is open: show it as a message (closed apps get the system notification).
  void _onPush(RemoteMessage m) {
    _keepNotice(m);
    if (m.data['type'] == 'guardian_alert' && m.data['kind'] == 'invite') _state.refreshGuardianRequests().ignore();
    final ctx = navigatorKey.currentContext;
    final title = m.notification?.title;
    if (ctx == null || title == null) return;
    final link = guardianAlertLink(m.data);
    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
      content: Text(title),
      duration: link == null ? const Duration(seconds: 4) : const Duration(seconds: 15),
      action: link == null
          ? null
          : SnackBarAction(
              label: 'Open',
              onPressed: () => launchUrl(link, mode: LaunchMode.externalApplication).ignore(),
            ),
    ));
    if (m.data['type'] == 'guardian_status') AppScope.read(context).refreshGuardians(quiet: true);
  }

  /// A tapped Phase 2 notification (community report, Rakshak, plan) opens its page.
  void _openNoticePage(String? type) {
    final page = noticePage(type);
    final nav = navigatorKey.currentState;
    if (page == null || nav == null || _state.stage != Stage.home) return;
    nav.push(MaterialPageRoute(builder: (_) => page));
  }

  void _keepNotice(RemoteMessage m) {
    final title = m.notification?.title;
    if (title == null) return;
    _state.addNotice(title, m.notification?.body, type: m.data['type'] as String?, at: m.sentTime);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    // A launch request that arrived before login finished is handled once we reach Home.
    if (state.stage == Stage.home && state.launchAction.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _onLaunch());
    }
    if (state.updateRequired) return const _UpdateRequired();
    return switch (state.stage) {
      Stage.loading => const _Loading(),
      Stage.welcome => const WelcomeScreen(),
      Stage.login => LoginScreen(signUp: state.preferSignUp),
      Stage.consent => const ConsentScreen(),
      Stage.profile => const ProfileScreen(),
      Stage.guardians => const GuardiansScreen(setupStep: true),
      Stage.safetySetup => const SafetySetupScreen(setupStep: true),
      Stage.home => const Shell(),
    };
  }
}

/// Only seen when start-up is slow (over 3 seconds): the logo and a spinner, never a blank screen.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.cream,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/images/logo.png', width: 96, height: 96, semanticLabel: 'Sarthi Rakshak'),
            const SizedBox(height: 24),
            const
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3, color: AppColors.red)),
          ]),
        ),
      );
}

/// Shown when Settings asks for a newer app. Calling 112 always stays possible.
class _UpdateRequired extends StatelessWidget {
  const _UpdateRequired();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.system_update, size: 56),
                const SizedBox(height: 20),
                const Text('Please update the app',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                const Text(
                  'A newer version of Sarthi Rakshak is needed to keep your safety features working. '
                  'It takes a minute.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () =>
                      launchUrl(Uri.parse('market://details?id=com.sarthirakshak.app'), mode: LaunchMode.externalApplication).ignore(),
                  child: const Text('Update now'),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => launchUrl(Uri.parse('tel:112')).ignore(),
                  child: const Text('Call 112'),
                ),
              ],
            ),
          ),
        ),
      );
}
