import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../api/api_client.dart';
import '../api/models.dart';
import '../config.dart';
import '../api/phase2_api.dart';
import 'vault_session.dart';
import '../engine/engine.dart';

const _uuid = Uuid();

/// Where the app should be: decided from the session and the user's setup.
enum Stage { loading, welcome, login, consent, profile, guardians, safetySetup, home }

/// App-wide state: session, the user, guardians, and the bridge to the safety engine.
class AppState extends ChangeNotifier {
  AppState({ApiClient? api, SafetyEngine? engine, FlutterSecureStorage? storage})
      : api = api ?? ApiClient(),
        engine = engine ?? SafetyEngine(),
        _storage = storage ?? const FlutterSecureStorage() {
    this.api.onSessionEnded = () => unawaited(_endLocally());
  }

  final ApiClient api;
  final SafetyEngine engine;
  final FlutterSecureStorage _storage;

  Stage stage = Stage.loading;
  Me? me;

  /// This install's build number (0 until read from the phone). Used by the "update required" rule.
  int appBuildCode = 0;

  /// True when Settings asks for a newer app than this one. Never blocks while an SOS or journey
  /// is running (the safety engine is busy).
  bool get updateRequired {
    final min = me?.rules['app.min_version_code']?.round() ?? 0;
    return stage == Stage.home && appBuildCode > 0 && min > appBuildCode && engineState == EngineState.idle;
  }
  List<Guardian> guardians = const [];

  /// People who asked this user to be their guardian and wait for an answer. Read from the server
  /// each time the app opens, so a missed notification or link never loses one.
  List<GuardianRequest> guardianRequests = const [];
  EngineState engineState = EngineState.idle;
  StreamSubscription<EngineEvent>? _events;

  /// Pending "open the SOS countdown / check-in" request from the widget, tile or a notification.
  final ValueNotifier<Map<dynamic, dynamic>?> launchAction = ValueNotifier(null);

  /// The check-in the engine asks the user to answer (null when none).
  final ValueNotifier<Map<dynamic, dynamic>?> checkinAlert = ValueNotifier(null);

  /// Goes up each time a recording finished playing.
  final ValueNotifier<int> playbackDone = ValueNotifier(0);

  /// Profile photo kept on this phone (shown even when the server has no file storage).
  Uint8List? localPhoto;

  String get _photoKey => 'profile_photo_${me?.id ?? ''}';

  Future<void> _loadLocalPhoto() async {
    final saved = (await SharedPreferences.getInstance()).getString(_photoKey);
    localPhoto = saved == null ? null : base64Decode(saved);
  }

  Future<void> setLocalPhoto(Uint8List bytes) async {
    localPhoto = bytes;
    await (await SharedPreferences.getInstance()).setString(_photoKey, base64Encode(bytes));
    notifyListeners();
  }

  /// Notifications this phone received (newest first, at most 50), for the bell on Home.
  List<AppNotice> notices = const [];

  /// When the user last opened the notifications list (the bell shows a dot for newer ones).
  DateTime? noticesSeenAt;

  bool get hasUnreadNotices => notices.isNotEmpty && (noticesSeenAt == null || notices.first.at.isAfter(noticesSeenAt!));

  String get _noticesKey => 'notices_${me?.id ?? ''}';
  String get _noticesSeenKey => 'notices_seen_${me?.id ?? ''}';

  Future<void> _loadNotices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_noticesKey);
      notices = raw == null
          ? const []
          : (jsonDecode(raw) as List).map((j) => AppNotice.fromJson(j as Map<String, dynamic>)).toList();
      final seen = prefs.getInt(_noticesSeenKey);
      noticesSeenAt = seen == null ? null : DateTime.fromMillisecondsSinceEpoch(seen);
    } catch (_) {
      notices = const [];
    }
  }

  static const _pendingNoticesKey = 'pending_notices';

  /// A guardian alert that came while the app was closed (the push handler runs on its own then,
  /// with no signed-in user): kept here until the app opens and adds it to the list.
  static Future<void> queueNotice(String title, String? body, {String? type, DateTime? at}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final list = (jsonDecode(prefs.getString(_pendingNoticesKey) ?? '[]') as List).cast<Map<String, dynamic>>();
    list.add(AppNotice(title: title, body: body, type: type, at: at ?? DateTime.now()).toJson());
    await prefs.setString(_pendingNoticesKey, jsonEncode(list.length > 50 ? list.sublist(list.length - 50) : list));
  }

  /// Adds the alerts that came while the app was closed (on start and when the app comes back).
  Future<void> takePendingNotices() async {
    if (me == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload(); // written by the push handler, outside this app's memory
      final raw = prefs.getString(_pendingNoticesKey);
      if (raw == null) return;
      await prefs.remove(_pendingNoticesKey);
      for (final j in (jsonDecode(raw) as List)) {
        final n = AppNotice.fromJson(j as Map<String, dynamic>);
        await addNotice(n.title, n.body, type: n.type, at: n.at);
      }
    } catch (_) {}
  }

  /// Keeps a notification (a push received while the app is open, or one the user tapped).
  Future<void> addNotice(String title, String? body, {String? type, DateTime? at}) async {
    if (me == null || title.trim().isEmpty) return;
    final n = AppNotice(title: title, body: body, type: type, at: at ?? DateTime.now());
    // The same push can arrive twice (open + tapped): keep one.
    if (notices.any((o) => o.title == n.title && o.body == n.body && o.at.difference(n.at).inSeconds.abs() < 60)) return;
    // Newest first, also for alerts kept while the app was closed and added later.
    notices = ([n, ...notices]..sort((a, b) => b.at.compareTo(a.at))).take(50).toList();
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance())
          .setString(_noticesKey, jsonEncode(notices.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> markNoticesSeen() async {
    noticesSeenAt = DateTime.now();
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setInt(_noticesSeenKey, noticesSeenAt!.millisecondsSinceEpoch);
    } catch (_) {}
  }

  static const _tokenKey = 'session_token';
  static const _seenWelcomeKey = 'seen_welcome';
  static const _setupDoneKey = 'setup_done';
  static const _deviceIdKey = 'device_id';

  /// The loading screen must never last: every step below has a time limit and a failure of any
  /// kind (not only a network one) moves the app on. Before, one unexpected error (a Keystore or
  /// secure-storage problem on some phones, a bad reply) left the spinner on screen for good.
  static const _bootLimit = Duration(seconds: 25);

  /// How long the first "who am I" call may take before the app opens in offline mode and keeps
  /// trying in the background (a sleeping test server can take a minute to wake).
  static const _meLimit = Duration(seconds: 8);

  Future<void> start() async {
    _events ??= engine.events.listen(_onEngineEvent, onError: (_) {});
    try {
      await _boot().timeout(_bootLimit);
    } catch (e) {
      debugPrint('Start-up did not finish normally: $e');
      if (stage == Stage.loading) {
        // A session exists on this phone: open the app (the engine works offline). Otherwise login.
        stage = api.token != null ? Stage.home : Stage.login;
      }
    }
    unawaited(_refreshEngineState());
    unawaited(_takeLaunchAction());
    notifyListeners();
  }

  Future<void> _boot() async {
    String? token;
    bool seenWelcome = false;
    try {
      seenWelcome = (await SharedPreferences.getInstance()).getBool(_seenWelcomeKey) ?? false;
    } catch (_) {}
    try {
      token = await _storage.read(key: _tokenKey).timeout(const Duration(seconds: 6));
    } catch (e) {
      // Secure storage can fail on some phones (damaged Keystore key after a restore or update).
      // The saved session cannot be read: clear it and ask the user to log in again.
      debugPrint('Secure storage unreadable: $e');
      try {
        await _storage.deleteAll().timeout(const Duration(seconds: 4));
      } catch (_) {}
      token = null;
    }
    if (token == null) {
      stage = seenWelcome ? Stage.login : Stage.welcome;
      notifyListeners();
      return;
    }
    api.token = token;
    try {
      me = await api.me().timeout(_meLimit);
      await _afterLogin(token);
    } on ApiException catch (e) {
      if (e.notLoggedIn) {
        await _endLocally();
        return;
      }
      _openOffline(token);
    } on TimeoutException {
      _openOffline(token);
    } catch (e) {
      // Anything else (a reply the app cannot read, a native error): do not get stuck.
      debugPrint('Start-up error: $e');
      if (me != null) {
        stage = await _stageFor(me!).catchError((_) => Stage.home);
      } else {
        _openOffline(token);
      }
    }
    await _refreshEngineState();
  }

  /// No answer from the server yet: open Home (the safety engine works without internet) and keep
  /// asking in the background until the server answers.
  void _openOffline(String token) {
    stage = Stage.home;
    notifyListeners();
    unawaited(_retryMe(token));
  }

  Future<void> _retryMe(String token) async {
    for (var i = 0; i < 12; i++) {
      await Future<void>.delayed(Duration(seconds: i < 3 ? 10 : 30));
      if (api.token != token) return; // logged out or changed meanwhile
      try {
        me = await api.me();
        await _afterLogin(token);
        notifyListeners();
        return;
      } on ApiException catch (e) {
        if (e.notLoggedIn) return; // api.onSessionEnded already handled it
      } catch (_) {}
    }
  }

  /// The onboarding's "Get started" opens the Create account page, "Log in" opens Log in.
  bool preferSignUp = false;

  void backToWelcome() {
    stage = Stage.welcome;
    notifyListeners();
  }

  Future<void> markWelcomeSeen() async {
    (await SharedPreferences.getInstance()).setBool(_seenWelcomeKey, true);
    stage = Stage.login;
    notifyListeners();
  }

  /// Name typed on the Sign up page; saved once the user has accepted the terms.
  String? _signUpName;

  /// After Firebase confirmed the OTP. [signUpName]: from the Sign up page.
  Future<void> loginWithFirebaseToken(String idToken, {String? signUpName}) async {
    _signUpName = signUpName;
    final (token, user, _) = await api.login(idToken);
    api.token = token;
    me = user;
    await _storage.write(key: _tokenKey, value: token);
    await _afterLogin(token);
    notifyListeners();
  }

  /// Development only (debug builds with DEV_LOGIN): the server's test number and code.
  Future<void> loginWithDevCode(String phone, String code, {String? signUpName}) async {
    _signUpName = signUpName;
    final (token, user, _) = await api.devLogin(phone, code);
    api.token = token;
    me = user;
    await _storage.write(key: _tokenKey, value: token);
    await _afterLogin(token);
    notifyListeners();
  }

  Future<void> _afterLogin(String token) async {
    final m = me!;
    try {
      await _loadLocalPhoto();
    } catch (_) {}
    await _loadNotices();
    await takePendingNotices();
    try {
      await engine.setSession(api.baseUrl, token, m.firstName.isEmpty ? 'Someone' : m.firstName, userId: m.id).timeout(const Duration(seconds: 5));
    } catch (e) {
      // The engine keeps its last session; a failure here must never block the app from opening.
      debugPrint('Engine session not updated: $e');
    }
    if (m.consentGiven) await _saveSignUpName();
    stage = await _stageFor(me!);
    // Loaded in the background: the next screen opens at once (the stage needs only `me`).
    unawaited(refreshGuardians(quiet: true).catchError((_) {}));
    unawaited(registerDevice());
    unawaited(syncPhase2());
  }

  // ---- Phase 2 --------------------------------------------------------------------------------

  /// The evidence vault while it is open (the key is only in memory, for 2 minutes after the
  /// app was last used).
  late final VaultSession vault = VaultSession(this);

  /// SOS triggers (shake, voice, drive, fall, discreet) as saved on the server.
  SosTriggerSettings triggers = SosTriggerSettings();

  /// Full-day location as saved on the server.
  DailyTracking daily = DailyTracking.off;

  /// Voice SOS phrase and language: kept on this phone only (never sent anywhere).
  String voicePhrase = '';
  String voiceLang = 'en';

  /// Voice SOS listens all the time, not only during journeys. Off unless the user turned it on.
  bool voiceAlways = false;

  /// Goes up when a voice-model download makes progress (0–100).
  final ValueNotifier<int> voiceDownload = ValueNotifier(0);

  /// A Phase 2 feature switched on by the admins (staged release); on when the server is older.
  bool feature(String name) => (me?.rules['feature.$name'] ?? 1) >= 1;

  /// A Phase 3 feature: off until the server switches it on (or this is a PHASE3 test build), so a
  /// server without the Phase 3 endpoints never shows a dead screen.
  bool feature3(String name) => AppConfig.phase3 || (me?.rules['feature.$name'] ?? 0) >= 1;

  /// A Phase 4 feature (Night Mode, Safe Places, Women, Legal, Child): off until the admins switch it on.
  bool feature4(String name) => (me?.rules['feature.$name'] ?? 0) >= 1;

  String get _voiceKey => 'voice_${me?.id ?? ''}';
  String get _voiceAlwaysKey => 'voice_always_${me?.id ?? ''}';

  /// Loads the Phase 2 settings and hands them to the safety engine (it keeps them across restarts).
  Future<void> syncPhase2() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getStringList(_voiceKey);
      if (v != null && v.length == 2) {
        voicePhrase = v[0];
        voiceLang = v[1];
      }
      voiceAlways = prefs.getBool(_voiceAlwaysKey) ?? false;
      triggers = await api.sosTriggers();
      _triggersKnown = true;
      _phase2Tries = 0;
    } catch (_) {
      // Offline, a server still waking up, or an older server: the engine keeps what it had, and
      // the app asks again. Without this, a login while the server was slow showed every switch
      // (Voice SOS too) as off until the app was restarted.
      _retryPhase2();
    }
    try {
      daily = await api.dailyTracking();
      dailyKnown = true;
    } catch (_) {
      // The same.
    }
    await _configureEngine();
    notifyListeners();
  }

  int _phase2Tries = 0;
  Timer? _phase2Retry;

  /// Waits before each new try to load the SOS trigger settings.
  @visibleForTesting
  static List<Duration> phase2RetryDelays = const [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
  ];

  void _retryPhase2() {
    if (me == null || _phase2Tries >= phase2RetryDelays.length) return;
    _phase2Retry?.cancel();
    _phase2Retry = Timer(phase2RetryDelays[_phase2Tries++], () {
      if (me != null && !_triggersKnown) syncPhase2().ignore();
    });
  }

  /// Back in the app: settings that could not be loaded yet are asked for again.
  void retrySettingsIfMissing() {
    if (me == null || _triggersKnown) return;
    _phase2Tries = 0;
    syncPhase2().ignore();
  }

  /// False until the server answered (or the user changed it here): the defaults are not the user's
  /// settings and must never reach the engine, or a slow server would switch everything off.
  bool _triggersKnown = false;
  bool dailyKnown = false;

  /// Tells the engine to check again, e.g. after location was allowed in the phone's settings.
  Future<void> recheckDaily() => dailyKnown ? _configureEngine() : syncPhase2();

  Future<void> _configureEngine() async {
    final rules = me?.rules ?? const {};
    num rule(String k, num d) => rules[k] ?? d;
    try {
      await engine.configure(
        triggers: !_triggersKnown ? null : {
          ...triggers.toJson(),
          'voiceOn': triggers.voiceOn && voicePhrase.isNotEmpty,
          'voiceAlways': voiceAlways,
          'voicePhrase': voicePhrase,
          'voiceLang': voiceLang,
          'shakeG': rule('detection.shake_g_x10', 25) / 10,
          'crashG': rule('detection.crash_g_x10', 40) / 10,
          'fallG': rule('detection.fall_g_x10', 30) / 10,
          'countdownSeconds': rule('detection.countdown_seconds', 10),
          // The engine's own countdown (shake / voice heard while the app is not on screen).
          'sosCountdownSeconds': rule('sos.countdown_seconds', 5),
          'featureShake': feature('shake'),
          'featureVoice': feature('voice'),
          'featureCrash': feature('crash'),
          'featureFall': feature('fall'),
          'featurePhotos': feature('photos'),
          'photoPairsMax': rule('sos.photo_pairs_max', 3),
        },
        daily: !dailyKnown ? null : {
          'enabled': daily.enabled && feature('daily_location'),
          'pausedUntil': daily.pausedUntil?.millisecondsSinceEpoch ?? 0,
          'batteryPausePct': rule('daily.battery_pause_pct', 20),
        },
      );
    } catch (_) {
      // The engine is not available (e.g. tests).
    }
  }

  /// Changes saved one after the other (newest last), so quick taps never cross on the server.
  Future<void> _saving = Future.value();
  int _triggerChanges = 0;
  int _dailyChanges = 0;

  /// The switch moves at once (and the phone uses the new setting at once); the server is told
  /// right after. If the server refuses, the switch goes back and the error is shown.
  Future<void> saveTriggers(Map<String, Object?> change) async {
    final before = triggers;
    final n = ++_triggerChanges;
    triggers = SosTriggerSettings.fromJson({...triggers.toJson(), ...change});
    final known = _triggersKnown;
    _triggersKnown = true;
    notifyListeners();
    unawaited(_configureEngine());
    final done = _saving.then((_) => api.saveSosTriggers(change));
    _saving = done.then((_) {}, onError: (_) {});
    try {
      final saved = await done;
      if (n == _triggerChanges) triggers = saved; // no newer tap since: take the server's copy
    } catch (_) {
      if (n == _triggerChanges) {
        triggers = before;
        unawaited(_configureEngine().whenComplete(() => _triggersKnown = known));
      }
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  }

  Future<void> saveVoicePhrase(String phrase, String lang) async {
    voicePhrase = phrase.trim();
    voiceLang = lang;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_voiceKey, [voicePhrase, voiceLang]);
    await _configureEngine();
    notifyListeners();
  }

  /// "Only during journeys" or "Always": kept on this phone, like the phrase.
  Future<void> saveVoiceAlways(bool on) async {
    voiceAlways = on;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_voiceAlwaysKey, on);
    // The engine takes it together with the other trigger settings: load them if they are not here yet.
    await (_triggersKnown ? _configureEngine() : syncPhase2());
  }

  /// Same as [saveTriggers]: the switch moves at once, the server is told right after.
  Future<void> saveDaily(Map<String, Object?> change) async {
    final before = daily;
    final known = dailyKnown;
    dailyKnown = true;
    final n = ++_dailyChanges;
    daily = DailyTracking(
      enabled: change.containsKey('enabled') ? change['enabled']! as bool : daily.enabled,
      pausedUntil: change.containsKey('pausedUntil')
          ? (change['pausedUntil'] == null ? null : DateTime.parse(change['pausedUntil']! as String).toLocal())
          : daily.pausedUntil,
      retentionDays: (change['retentionDays'] as int?) ?? daily.retentionDays,
      consentVersion: (change['consentVersion'] as String?) ?? daily.consentVersion,
    );
    notifyListeners();
    unawaited(_configureEngine());
    final done = _saving.then((_) => api.saveDailyTracking(change));
    _saving = done.then((_) {}, onError: (_) {});
    try {
      final saved = await done;
      if (n == _dailyChanges) daily = saved;
    } catch (_) {
      if (n == _dailyChanges) {
        daily = before;
        unawaited(_configureEngine().whenComplete(() => dailyKnown = known));
      }
      notifyListeners();
      rethrow;
    }
    notifyListeners();
  }

  /// Saves the Sign up name if the account has no name yet (needs the terms accepted first).
  Future<void> _saveSignUpName() async {
    final name = _signUpName?.trim();
    _signUpName = null;
    if (name == null || name.isEmpty || (me?.name ?? '').trim().isNotEmpty) return;
    try {
      me = await api.updateProfile(name: name);
      await engine.setSession(api.baseUrl, api.token!, me!.firstName, userId: me!.id);
    } on ApiException {
      // The profile step asks for the name instead.
    }
  }

  Future<Stage> _stageFor(Me m) async {
    if (!m.consentGiven) return Stage.consent;
    if ((m.name ?? '').trim().isEmpty) return Stage.profile;
    var done = false;
    try {
      done = (await SharedPreferences.getInstance()).getBool(_setupDoneKey) ?? false;
    } catch (_) {}
    if (done) return Stage.home;
    if (m.guardiansCount == 0) return Stage.guardians;
    return Stage.safetySetup;
  }

  Future<void> giveConsent() async {
    me = await api.giveConsent();
    await _saveSignUpName();
    stage = await _stageFor(me!);
    notifyListeners();
  }

  Future<void> profileSaved(Me updated) async {
    me = updated;
    await engine.setSession(api.baseUrl, api.token!, updated.firstName, userId: updated.id);
    if (stage == Stage.profile) stage = await _stageFor(updated);
    notifyListeners();
  }

  void guardiansStepDone() {
    stage = Stage.safetySetup;
    notifyListeners();
  }

  Future<void> setupDone() async {
    (await SharedPreferences.getInstance()).setBool(_setupDoneKey, true);
    stage = Stage.home;
    notifyListeners();
  }

  Future<void> refreshMe() async {
    try {
      me = await api.me();
      notifyListeners();
    } on ApiException {
      // keep the last known
    }
  }

  Future<void> refreshGuardianRequests() async {
    final user = me?.id;
    if (user == null) return;
    try {
      final found = await api.guardianRequests();
      if (me?.id != user) return; // logged out meanwhile
      guardianRequests = found;
      notifyListeners();
    } catch (_) {
      // Offline, or an older server without this: keep what is shown.
    }
  }

  Future<void> answerGuardianRequest(GuardianRequest r, {required bool accept}) async {
    try {
      await api.answerGuardianRequest(r.id, accept: accept);
    } on ApiException catch (e) {
      // Already answered with the link, or taken back: it must not stay on the screen.
      if (e.code == 'not_found') await refreshGuardianRequests();
      rethrow;
    }
    guardianRequests = guardianRequests.where((o) => o.id != r.id).toList();
    notifyListeners();
  }

  Future<void> refreshGuardians({bool quiet = false}) async {
    unawaited(refreshGuardianRequests());
    try {
      guardians = await api.guardians();
      await engine.cacheGuardians(guardians);
      if (!quiet) notifyListeners();
    } on ApiException {
      if (!quiet) rethrow;
    }
  }

  /// Phone details, permissions and push token for the server (admin "Setup complete").
  Future<void> registerDevice() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var deviceId = prefs.getString(_deviceIdKey);
      if (deviceId == null) {
        deviceId = _uuid.v4();
        await prefs.setString(_deviceIdKey, deviceId);
      }
      final info = await engine.deviceInfo();
      String? pushToken;
      if (Firebase.apps.isNotEmpty) {
        // getToken (registration token) is what the server's firebase-admin send() expects.
        // ignore: deprecated_member_use
        pushToken = await FirebaseMessaging.instance.getToken().timeout(const Duration(seconds: 10));
      }
      final codeMatch = RegExp(r'\((\d+)\)').firstMatch((info['appVersion'] as String?) ?? '');
      final code = int.tryParse(codeMatch?.group(1) ?? '') ?? 0;
      if (code != appBuildCode) {
        appBuildCode = code;
        notifyListeners();
      }
      await api.saveDevice({
        'deviceId': deviceId,
        'model': (info['model'] as String?) ?? 'Android',
        'androidVersion': (info['androidVersion'] as String?) ?? '?',
        'appVersion': (info['appVersion'] as String?) ?? '?',
        'pushToken': pushToken,
        'permissions': {
          'location': await Permission.locationAlways.isGranted || await Permission.location.isGranted,
          'notifications': await Permission.notification.isGranted,
          'sms': await Permission.sms.isGranted,
          'microphone': await Permission.microphone.isGranted,
          'camera': await Permission.camera.isGranted,
          'voiceSos': voiceAlways,
        },
        'batteryOptimisationOff': await engine.batteryOptimisationOff(),
      });
    } catch (e) {
      debugPrint('Device details not sent: $e');
    }
  }

  /// Logs out on this phone at once; the server is told in the background (it may be slow or
  /// asleep, and ending locally is enough: the old token is never used again).
  Future<void> logout() async {
    // "Available now" ends with the session: told with the current token, before it is cleared.
    if (rakshakAvailable.value.until != null) {
      unawaited(api.rakshakPresenceOff().timeout(const Duration(seconds: 15)).catchError((_) {}));
      rakshakAvailable.value = (until: null, reason: 'logout');
    }
    // The request takes the current token now, before it is cleared below.
    unawaited(api.logout().timeout(const Duration(seconds: 15)).catchError((_) {}));
    await _endLocally();
  }

  /// After "Delete my account" succeeded.
  Future<void> accountDeleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await _endLocally(accountDeleted: true);
  }

  Future<void> _endLocally({bool accountDeleted = false}) async {
    await _storage.delete(key: _tokenKey);
    // The photo is private: the next person to log in on this phone must not see it.
    if (me != null) {
      final prefs = await SharedPreferences.getInstance();
      prefs.remove(_photoKey).ignore();
      prefs.remove(_noticesKey).ignore();
      prefs.remove(_noticesSeenKey).ignore();
    }
    localPhoto = null;
    notices = const [];
    noticesSeenAt = null;
    triggers = SosTriggerSettings();
    daily = DailyTracking.off;
    _triggersKnown = false;
    dailyKnown = false;
    _phase2Retry?.cancel();
    _phase2Tries = 0;
    voicePhrase = '';
    voiceLang = 'en';
    voiceAlways = false;
    vault.lock();
    api.token = null;
    me = null;
    guardians = const [];
    guardianRequests = const [];
    openSos = null;
    stoppingSosId = null;
    try {
      await engine.clearSession(accountDeleted: accountDeleted);
    } catch (_) {}
    stage = accountDeleted ? Stage.welcome : Stage.login;
    notifyListeners();
  }

  @visibleForTesting
  void handleEngineEvent(EngineEvent e) => _onEngineEvent(e);

  void _onEngineEvent(EngineEvent e) {
    switch (e.type) {
      case 'state':
        final before = engineState.sosId;
        engineState = EngineState(e.data);
        if (before != null && engineState.sosId == null) openSos = null; // just ended here
        if (engineState.sosId != stoppingSosId) stoppingSosId = null;
        notifyListeners();
      case 'checkin':
        checkinAlert.value = e.data;
      case 'launch':
        launchAction.value = e.data;
      case 'countdownCancelled':
        // The engine's own countdown (app not on screen) was cancelled: a false alarm, recorded
        // as when the countdown screen is cancelled. Nothing was sent to anyone.
        final id = '${e.data['sosId']}';
        final trigger = '${e.data['trigger']}';
        final startedAt = DateTime.fromMillisecondsSinceEpoch((e.data['startedAt'] as int?) ?? 0);
        unawaited(api.reportCancelledSos(id, trigger, startedAt).catchError((_) {}));
        unawaited(api.falseAlarm(id, trigger).catchError((_) {}));
      case 'playback':
        playbackDone.value++;
      case 'voiceDownload':
        voiceDownload.value = (e.data['progress'] as int?) ?? 0;
      case 'rakshakAvailable':
        final until = (e.data['until'] as int?) ?? 0;
        rakshakAvailable.value = (
          until: (e.data['on'] == true && until > 0) ? DateTime.fromMillisecondsSinceEpoch(until) : null,
          reason: e.data['reason'] as String?,
        );
    }
  }

  /// Rakshak "Available now": when it ends (null = off), and why it last stopped (e.g. "time_up").
  final ValueNotifier<({DateTime? until, String? reason})> rakshakAvailable = ValueNotifier((until: null, reason: null));

  Future<void> _refreshEngineState() async {
    try {
      engineState = await engine.state();
    } catch (_) {}
  }

  Future<void> _takeLaunchAction() async {
    try {
      final action = await engine.takeLaunchAction();
      if (action != null) launchAction.value = action;
    } catch (_) {}
  }

  /// An SOS the server still has as active although this phone is not running one (for example after
  /// the app was installed again). Home shows it, so it can be stopped.
  Sos? openSos;

  Future<void> checkOpenSos() async {
    final token = api.token;
    try {
      final found = await api.activeSos();
      if (api.token != token) return; // logged out meanwhile
      openSos = found;
      notifyListeners();
      // This phone runs an SOS the server does not have as active: did it end there?
      final running = engineState.sosId;
      if (running != null && running != found?.id && engineState.sosSentToServer) {
        await endIfEndedOnServer(await api.sos(running));
      }
    } catch (_) {
      // Offline: asked again the next time Home loads.
    }
  }

  /// The SOS the user just stopped, until the engine has stopped it (it may be busy for a moment).
  String? stoppingSosId;

  /// "I'm safe" for the SOS this phone is running.
  Future<void> endRunningSos(String sosId) async {
    stoppingSosId = sosId;
    notifyListeners();
    try {
      await engine.endSos(sosId);
    } catch (_) {
      stoppingSosId = null;
      notifyListeners();
      rethrow;
    }
  }

  /// [sos] (from the server) has ended, e.g. stopped from History or another phone, but this phone
  /// still runs it: it stops here too. Only the user can end an SOS, so nothing is lost.
  Future<void> endIfEndedOnServer(Sos sos) async {
    if (sos.status != 'ended' || engineState.sosId != sos.id) return;
    await endRunningSos(sos.id);
  }

  /// "I'm safe" for any SOS of this user, also one this phone is not running. The engine ends what it
  /// is running (works offline); the server is told directly as well (safe to repeat). Throws when
  /// only the server could end it and did not.
  Future<void> stopSos(String sosId) async {
    await _refreshEngineState();
    final running = engineState.sosId;
    if (running != null) await endRunningSos(running);
    try {
      await api.endSos(sosId);
    } catch (_) {
      if (running != sosId) rethrow;
    }
    if (openSos?.id == sosId) openSos = null;
    notifyListeners();
  }

  String newId() => _uuid.v4();

  @override
  void dispose() {
    _events?.cancel();
    super.dispose();
  }
}

/// Gives every screen access to [AppState].
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

bool get firebaseReady => AppConfig.firebaseConfigured && Firebase.apps.isNotEmpty;

/// One notification shown in the Notifications list.
class AppNotice {
  AppNotice({required this.title, this.body, this.type, required this.at});
  final String title;
  final String? body;

  /// The push type from the server (guardian_status, show_call_112, checkin_no_reply).
  final String? type;
  final DateTime at;

  factory AppNotice.fromJson(Map<String, dynamic> j) => AppNotice(
        title: j['title'] as String,
        body: j['body'] as String?,
        type: j['type'] as String?,
        at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      );

  Map<String, dynamic> toJson() => {'title': title, 'body': body, 'type': type, 'at': at.millisecondsSinceEpoch};
}
