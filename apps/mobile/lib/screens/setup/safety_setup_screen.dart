import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../guardians/guardians_screen.dart';
import '../settings/sos_triggers_screen.dart';

/// Battery-saving steps per phone brand (the brand is read from the phone).
const batteryGuides = <String, String>{
  'xiaomi': 'Settings → Apps → Manage apps → Sarthi Rakshak → Battery saver → No restrictions. Also turn on Autostart.',
  'redmi': 'Settings → Apps → Manage apps → Sarthi Rakshak → Battery saver → No restrictions. Also turn on Autostart.',
  'poco': 'Settings → Apps → Manage apps → Sarthi Rakshak → Battery saver → No restrictions. Also turn on Autostart.',
  'samsung': 'Settings → Battery → Background usage limits → Never sleeping apps → add Sarthi Rakshak.',
  'oppo':
      'Settings → Battery → More settings → Optimise battery use → Sarthi Rakshak → Don’t optimise. Allow Auto launch.',
  'realme': 'Settings → Battery → App battery management → Sarthi Rakshak → Allow background activity and Auto launch.',
  'vivo': 'Settings → Battery → Background power consumption → Sarthi Rakshak → Allow. Turn on Autostart in i Manager.',
  'oneplus': 'Settings → Battery → Battery optimisation → Sarthi Rakshak → Don’t optimise.',
  'motorola': 'Settings → Apps → Sarthi Rakshak → Battery → Unrestricted.',
  'google': 'Settings → Apps → Sarthi Rakshak → Battery → Unrestricted.',
};

/// Safety setup (setup step 2 of 2 and Settings → Safety setup): permissions, battery, test SOS.
class SafetySetupScreen extends StatefulWidget {
  const SafetySetupScreen({super.key, this.setupStep = false});
  final bool setupStep;

  @override
  State<SafetySetupScreen> createState() => _SafetySetupScreenState();
}

class _SafetySetupScreenState extends State<SafetySetupScreen> with WidgetsBindingObserver {
  bool _location = false;
  bool _locationAlways = false;
  bool _notifications = false;
  bool _sms = false;
  bool _microphone = false;
  bool _camera = false;
  bool _battery = false;
  String _brand = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Back from the phone's settings: check again.
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final engine = AppScope.read(context).engine;
    final info = await engine.deviceInfo();
    final results = await Future.wait([
      Permission.location.isGranted,
      Permission.locationAlways.isGranted,
      Permission.notification.isGranted,
      Permission.sms.isGranted,
      Permission.microphone.isGranted,
      Permission.camera.isGranted,
      engine.batteryOptimisationOff(),
    ]);
    if (!mounted) return;
    setState(() {
      _location = results[0];
      _locationAlways = results[1];
      _notifications = results[2];
      _sms = results[3];
      _microphone = results[4];
      _camera = results[5];
      _battery = results[6];
      _brand = ((info['manufacturer'] as String?) ?? '').toLowerCase();
    });
    AppScope.read(context).registerDevice();
  }

  Future<void> _ask(Permission p) async {
    final status = await p.request();
    if (p == Permission.sms && !status.isGranted) {
      await _smsHelp();
    } else if (status.isPermanentlyDenied) {
      await openAppSettings();
    }
    await _check();
  }

  /// Android 13+ blocks SMS permission for apps installed from an APK file ("restricted
  /// setting"): no dialog appears. The user has to allow restricted settings once in App info.
  /// (Apps installed from the Play Store are not affected.)
  Future<void> _smsHelp() async {
    if (!mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Allow SMS in settings'),
        content: const Text(
          'Android blocks SMS permission for apps installed from an APK file. To allow it:\n\n'
          '1. Tap Open settings (App info for Sarthi Rakshak).\n'
          '2. Tap ⋮ (top right) → Allow restricted settings, and confirm.\n'
          '3. Go to Permissions → SMS → Allow.\n'
          '4. Come back to this screen.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
    if (open ?? false) await openAppSettings();
  }

  bool _allowingAll = false;

  /// Asks for every missing permission one after the other (each is the phone's own dialog), then
  /// the battery setting. Ones the phone no longer asks for are turned on in App settings.
  Future<void> _allowAll() async {
    if (_allowingAll) return;
    setState(() => _allowingAll = true);
    final engine = AppScope.read(context).engine;
    var needsSettings = false;
    Future<void> ask(Permission p, bool have) async {
      if (have) return;
      final status = await p.request();
      if (status.isPermanentlyDenied) needsSettings = true;
    }

    try {
      await ask(Permission.location, _location);
      // "All the time" can only be asked for after "While using the app" was allowed.
      if (await Permission.location.isGranted) await ask(Permission.locationAlways, _locationAlways);
      await ask(Permission.notification, _notifications);
      await ask(Permission.microphone, _microphone);
      await ask(Permission.camera, _camera);
      await ask(Permission.sms, _sms);
      final smsBlocked = !await Permission.sms.isGranted;
      if (!_battery) await engine.askBatteryOptimisationOff();
      if (smsBlocked) {
        await _smsHelp(); // opens App info itself, where the other permissions can be turned on too
      } else if (needsSettings) {
        await openAppSettings();
      }
    } catch (_) {
      // A dialog that could not open: the rows below still show what is missing.
    } finally {
      if (mounted) setState(() => _allowingAll = false);
      await _check();
    }
  }

  Future<void> _testSos() async {
    final state = AppScope.read(context);
    if (!await confirm(
      context,
      'Send a test SOS?',
      'Your guardians who accepted get an SMS marked TEST. No action needed from them. (5 a day)',
      yes: 'Send test',
    )) {
      return;
    }
    try {
      await state.api.testSos(state.newId());
      if (mounted) showInfo(context, 'Test sent. Ask a guardian if they got it.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final accepted = state.guardians.where((g) => g.status == 'accepted').length;
    final protected = _location && _locationAlways && _notifications && _microphone && _battery && accepted > 0;
    // Everything the phone can be asked for (the guardian step needs the guardian, not the phone).
    final missingPermissions = !(_location && _locationAlways && _notifications && _microphone && _camera && _sms && _battery);
    final guide =
        batteryGuides.entries.where((e) => _brand.contains(e.key)).map((e) => e.value).firstOrNull ??
        'Settings → Apps → Sarthi Rakshak → Battery → Unrestricted (or “Don’t optimise”).';
    final locationOk = _location && _locationAlways;

    return Scaffold(
      // Opened as the first page (no back arrow): keep the title off the screen edge.
      appBar: AppBar(title: const Text('Safety setup'), titleSpacing: Navigator.canPop(context) ? null : 20),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text(
            protected
                ? 'You are protected. These keep SOS working when the screen is off or there is no internet.'
                : 'A few steps left. These help SOS work when the screen is off or there is no internet.',
            style: const TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.4),
          ),
          if (missingPermissions) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton.icon(
                key: const Key('allow-all'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.redSoft,
                  foregroundColor: AppColors.redDark,
                  elevation: 0,
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, fontFamily: AppColors.appFont),
                ),
                onPressed: _allowingAll ? null : _allowAll,
                icon: _allowingAll
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.done_all, size: 19),
                label: const Text('Allow all permissions'),
              ),
            ),
          ],
          const SizedBox(height: 16),
          AppCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                _Check(
                  icon: Icons.group_outlined,
                  title: 'Add a guardian',
                  text: accepted > 0
                      ? '$accepted ${accepted == 1 ? 'person' : 'people'} added'
                      : 'Ask them to open the invite SMS and tap Accept',
                  ok: accepted > 0,
                  onTap: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const GuardiansScreen())),
                ),
                _Check(
                  icon: Icons.location_on_outlined,
                  title: 'Allow location all the time',
                  text: 'So guardians can find you',
                  ok: locationOk,
                  onTap: () => _location ? _ask(Permission.locationAlways) : _ask(Permission.location),
                ),
                _Check(
                  icon: Icons.notifications_none,
                  title: 'Allow notifications',
                  text: 'For check-ins and replies',
                  ok: _notifications,
                  onTap: () => _ask(Permission.notification),
                ),
                _Check(
                  icon: Icons.mic_none,
                  title: 'Allow microphone',
                  text: 'Records audio during an SOS',
                  ok: _microphone,
                  onTap: () => _ask(Permission.microphone),
                ),
                _Check(
                  icon: Icons.photo_camera_outlined,
                  title: 'Allow camera',
                  text: 'Takes photos during an SOS, also with the screen off',
                  ok: _camera,
                  onTap: () => _ask(Permission.camera),
                ),
                _Check(
                  icon: Icons.sms_outlined,
                  title: 'Allow SMS',
                  text: 'Sends SOS without internet',
                  ok: _sms,
                  onTap: () => _ask(Permission.sms),
                ),
                _Check(
                  icon: Icons.battery_saver_outlined,
                  title: 'Turn battery saving off',
                  text: 'Keeps protection running',
                  ok: _battery,
                  onTap: () async {
                    await state.engine.askBatteryOptimisationOff();
                    await _check();
                    if (!context.mounted) return;
                    if (!_battery) showInfo(context, guide);
                  },
                ),
                _Check(
                  icon: Icons.mic_external_on_outlined,
                  title: 'Set up Voice SOS',
                  text: 'Optional',
                  ok: null,
                  last: true,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VoiceSetupScreen())),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            child: InkWell(
              key: const Key('test-sos'),
              borderRadius: BorderRadius.circular(24),
              onTap: accepted == 0 ? null : _testSos,
              child: SizedBox(
                height: 54,
                child: Center(
                  child: Text('Send a test SOS',
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: accepted == 0 ? AppColors.muted : AppColors.ink)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('go-home'),
            onPressed: () => widget.setupStep ? state.setupDone() : Navigator.maybePop(context),
            child: const Text('Go to home'),
          ),
        ],
      ),
    );
  }
}

/// One row of the setup card: icon tile, title, small text, a Done / Needed label and an arrow.
class _Check extends StatelessWidget {
  const _Check({
    required this.icon,
    required this.title,
    required this.text,
    required this.ok,
    required this.onTap,
    this.last = false,
  });
  final bool last;
  final IconData icon;
  final String title;
  final String text;

  /// true = Done, false = Needed, null = optional (no label).
  final bool? ok;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Column(children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                IconTile(icon, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, height: 1.2)),
                      const SizedBox(height: 2),
                      Text(text, style: const TextStyle(color: AppColors.muted, fontSize: 13, height: 1.3)),
                    ],
                  ),
                ),
                if (ok != null) ...[
                  const SizedBox(width: 8),
                  StatusPill(ok! ? 'Done' : 'Needed', color: ok! ? AppColors.green : AppColors.amber),
                ],
                const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 22),
              ],
            ),
          ),
        ),
        if (!last) const Divider(height: 1, thickness: 1, indent: 68, endIndent: 16, color: AppColors.line),
      ]);
}
