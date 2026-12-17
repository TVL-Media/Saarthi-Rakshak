import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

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
    final done = [
      _location,
      _locationAlways,
      _notifications,
      _microphone,
      _camera,
      _sms,
      _battery,
      accepted > 0,
    ].where((b) => b).length;
    final guide =
        batteryGuides.entries.where((e) => _brand.contains(e.key)).map((e) => e.value).firstOrNull ??
        'Settings → Apps → Sarthi Rakshak → Battery → Unrestricted (or “Don’t optimise”).';

    return Scaffold(
      appBar: AppBar(title: Text(widget.setupStep ? 'Step 2 of 2' : 'Safety setup')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          const ScreenTitle(
            'Keep protection on.',
            subtitle: 'These let SOS work even with the screen off or no internet.',
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: protected ? AppColors.greenSoft : AppColors.amberSoft,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    IconTile(
                      protected ? Icons.verified_user : Icons.warning_amber_rounded,
                      color: protected ? AppColors.green : AppColors.amber,
                      background: Colors.white,
                      size: 44,
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Text(
                        protected ? 'You are protected' : 'A few steps left',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: protected ? AppColors.green : AppColors.amber,
                        ),
                      ),
                    ),
                    Text(
                      '$done/8',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: protected ? AppColors.green : AppColors.amber,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: done / 8,
                    minHeight: 6,
                    backgroundColor: Colors.white,
                    color: protected ? AppColors.green : AppColors.amber,
                  ),
                ),
                if (missingPermissions) ...[
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('allow-all'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: _allowingAll ? null : _allowAll,
                      icon: _allowingAll
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.done_all),
                      label: const Text('Allow all'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _Check(
                  icon: Icons.location_on_outlined,
                  title: 'Location',
                  text: 'So guardians can find you during an SOS or journey.',
                  ok: _location,
                  onFix: () => _ask(Permission.location),
                ),
                _Check(
                  icon: Icons.my_location,
                  title: 'Location all the time',
                  text: _location
                      ? 'Keeps sharing when the screen is off. Choose “Allow all the time”.'
                      : 'Allow “Location” above first. Then choose “Allow all the time” here.',
                  ok: _locationAlways,
                  onFix: _location ? () => _ask(Permission.locationAlways) : null,
                ),
                _Check(
                  icon: Icons.notifications_none,
                  title: 'Notifications',
                  text: 'For check-ins and when a guardian responds.',
                  ok: _notifications,
                  onFix: () => _ask(Permission.notification),
                ),
                _Check(
                  icon: Icons.mic_none,
                  title: 'Microphone',
                  text: 'Records audio during an SOS. Only you can listen.',
                  ok: _microphone,
                  onFix: () => _ask(Permission.microphone),
                ),
                _Check(
                  icon: Icons.photo_camera_outlined,
                  title: 'Camera (recommended)',
                  text: 'Takes a few photos during an SOS for your guardians, also with the screen off.',
                  ok: _camera,
                  onFix: () => _ask(Permission.camera),
                ),
                _Check(
                  icon: Icons.sms_outlined,
                  title: 'SMS (recommended)',
                  text: 'Sends your SOS from your own SIM when there is no internet. Without it, your SMS app opens ready to send.',
                  ok: _sms,
                  onFix: () => _ask(Permission.sms),
                ),
                _Check(
                  icon: Icons.battery_saver_outlined,
                  title: 'Battery saving off for this app',
                  text: guide,
                  ok: _battery,
                  onFix: () async {
                    await state.engine.askBatteryOptimisationOff();
                    await _check();
                  },
                ),
                _Check(
                  icon: Icons.group_outlined,
                  title: 'At least one guardian accepted',
                  text: accepted > 0
                      ? '$accepted accepted'
                      : 'Ask your guardians to open the invite SMS and tap Accept.',
                  ok: accepted > 0,
                  onFix: null,
                  last: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: accepted == 0 ? null : _testSos,
            icon: const Icon(Icons.campaign_outlined),
            label: const Text('Send a test SOS'),
          ),
          const SizedBox(height: 12),
          if (widget.setupStep)
            FilledButton(onPressed: () => state.setupDone(), child: Text(protected ? 'Finish' : 'Finish later')),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check({
    required this.icon,
    required this.title,
    required this.text,
    required this.ok,
    required this.onFix,
    this.last = false,
  });
  final bool last;
  final IconData icon;
  final String title;
  final String text;
  final bool ok;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) => Container(
    decoration: last
        ? null
        : const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFF0ECE7))),
          ),
    padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconTile(
          ok ? Icons.check : icon,
          color: ok ? AppColors.green : AppColors.red,
          background: ok ? AppColors.greenSoft : AppColors.redSoft,
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 2),
              Text(text, style: const TextStyle(color: AppColors.muted, height: 1.35)),
              // Under the text, so the text keeps the full width on narrow phones / large text.
              if (!ok && onFix != null) ...[
                const SizedBox(height: 10),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    shape: const StadiumBorder(),
                  ),
                  onPressed: onFix,
                  child: const Text('Allow'),
                ),
              ],
            ],
          ),
        ),
      ],
    ),
  );
}
