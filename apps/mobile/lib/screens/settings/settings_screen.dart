import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../api/api_client.dart';
import '../../api/maps_service.dart';
import '../../api/models.dart';
import '../../config.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../auth/phone_otp.dart';
import '../legal/legal_screen.dart';
import '../sos/recordings_screen.dart';
import 'place_kinds.dart';
import 'sos_triggers_screen.dart';

/// Settings (design 89): language, notifications, discreet mode, permissions, saved places,
/// recordings, legal pages and deleting the account.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  bool _notificationsOn = true;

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
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final on = await Permission.notification.isGranted;
    if (mounted) setState(() => _notificationsOn = on);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.triggers;
    void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          MenuGroup(children: [
            MenuRow(
              icon: Icons.language,
              title: 'Language',
              trailing: const Row(mainAxisSize: MainAxisSize.min, children: [
                Text('English', style: TextStyle(fontSize: 16, color: AppColors.muted)),
                SizedBox(width: 6),
                Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
              ]),
              onTap: () => showInfo(context, 'English is the only language for now.'),
            ),
            MenuRow(
              icon: Icons.notifications_none,
              title: 'Notifications',
              subtitle: 'Check-ins and replies',
              trailing: Switch(
                key: const Key('notifications-switch'),
                value: _notificationsOn,
                onChanged: (_) => openAppSettings(),
              ),
              onTap: openAppSettings,
            ),
            MenuRow(
              icon: Icons.nightlight_outlined,
              title: 'Discreet mode',
              subtitle: 'Quiet, dark SOS countdown and a plain widget',
              trailing: Switch(
                key: const Key('discreet-switch'),
                value: t.quietCountdown,
                onChanged: (v) => state.saveTriggers({'quietCountdown': v}).catchError((Object e) {
                  if (context.mounted) showError(context, e);
                }),
              ),
              onTap: () => open(const DiscreetModeScreen()),
            ),
          ]),
          MenuGroup(children: [
            MenuRow(
              icon: Icons.lock_outline,
              title: 'App permissions',
              subtitle: 'What the app can use',
              onTap: () => open(const AppPermissionsScreen()),
            ),
            MenuRow(icon: Icons.location_on_outlined, title: 'Saved places', subtitle: 'Home, Office, Gym', onTap: () => open(const SavedPlacesScreen())),
            MenuRow(icon: Icons.mic_none, title: 'My recordings', subtitle: 'Audio from SOS', onTap: () => open(const RecordingsScreen())),
          ]),
          MenuGroup(children: [
            MenuRow(icon: Icons.description_outlined, title: 'Privacy Policy', onTap: () => LegalScreen.open(context, LegalPage.privacy)),
            MenuRow(icon: Icons.description_outlined, title: 'Terms and Conditions', onTap: () => LegalScreen.open(context, LegalPage.terms)),
          ]),
          const SizedBox(height: 4),
          Center(
            child: TextButton(
              key: const Key('delete-account'),
              onPressed: () => open(const DeleteAccountScreen()),
              child: const Text('Delete my account',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppColors.redDark)),
            ),
          ),
          const SizedBox(height: 12),
          // The app version and phone, so testers can tell which build each phone has.
          FutureBuilder<Map<dynamic, dynamic>>(
            future: state.engine.deviceInfo().catchError((_) => <dynamic, dynamic>{}),
            builder: (_, snap) {
              final i = snap.data;
              if (i == null || i['appVersion'] == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('Version ${i['appVersion']} · Android ${i['androidVersion'] ?? '?'} · ${i['model'] ?? ''}',
                    textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              );
            },
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Text(AppConfig.notMonitoring,
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4)),
          ),
        ],
      ),
    );
  }
}

/// App permissions (design 90): what is on and what is missing, with a button to the phone's settings.
class AppPermissionsScreen extends StatefulWidget {
  const AppPermissionsScreen({super.key});

  @override
  State<AppPermissionsScreen> createState() => _AppPermissionsScreenState();
}

class _AppPermissionsScreenState extends State<AppPermissionsScreen> with WidgetsBindingObserver {
  Map<String, bool> _on = {};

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
    if (s == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final engine = AppScope.read(context).engine;
    final r = await Future.wait([
      Permission.locationAlways.isGranted,
      Permission.notification.isGranted,
      Permission.microphone.isGranted,
      Permission.camera.isGranted,
      Permission.sms.isGranted,
      engine.batteryOptimisationOff(),
    ]);
    if (!mounted) return;
    setState(() => _on = {
          'location': r[0],
          'notifications': r[1],
          'microphone': r[2],
          'camera': r[3],
          'sms': r[4],
          'battery': r[5],
        });
  }

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, String title, String text, String key, {String off = 'Off'}) {
      final on = _on[key] ?? false;
      return MenuRow(
        icon: icon,
        title: title,
        subtitle: text,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          StatusPill(on ? 'On' : off, color: on ? AppColors.green : AppColors.amber),
          const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
        ]),
        onTap: openAppSettings,
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('App permissions')),
      body: Column(children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            children: [
              const Text('These help SOS work with the screen off or no internet.',
                  style: TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
              const SizedBox(height: 16),
              MenuGroup(children: [
                row(Icons.location_on_outlined, 'Location all the time', 'So guardians can find you', 'location'),
                row(Icons.notifications_none, 'Notifications', 'Check-ins and replies', 'notifications'),
                row(Icons.mic_none, 'Microphone', 'Voice SOS and recording', 'microphone'),
                row(Icons.photo_camera_outlined, 'Camera', 'Photos in an SOS', 'camera'),
                row(Icons.sms_outlined, 'SMS', 'SOS without internet', 'sms'),
                row(Icons.battery_saver_outlined, 'Battery saving off', 'Keeps protection running', 'battery', off: 'Needed'),
              ]),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: FilledButton(onPressed: openAppSettings, child: const Text('Open phone settings')),
        ),
      ]),
    );
  }
}

/// Home, Work and other places for Start journey.
class SavedPlacesScreen extends StatefulWidget {
  const SavedPlacesScreen({super.key});

  @override
  State<SavedPlacesScreen> createState() => _SavedPlacesScreenState();
}

class _SavedPlacesScreenState extends State<SavedPlacesScreen> {
  List<SavedPlace>? _places;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loadError = null);
    try {
      final p = await AppScope.read(context).api.places();
      if (mounted) setState(() => _places = p);
      unawaited(loadPlaceKinds().then((k) {
        if (mounted) setState(() => _kinds = k);
      }));
    } on ApiException catch (e) {
      if (mounted) setState(() => _loadError = e.message);
    } catch (e) {
      if (mounted) setState(() => _loadError = 'Could not load your places. Please try again.');
    }
  }

  Map<String, String> _kinds = const {};

  Future<void> _add(String kindKey, {SavedPlace? existing}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PlaceFormScreen(kind: placeKindByKey(kindKey), existing: existing)),
    );
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final places = _places;
    final home = places?.where((p) => p.label == 'home').firstOrNull;
    final work = places?.where((p) => p.label == 'work').firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Saved places')),
      body: places == null
          ? Center(
              child: _loadError == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_loadError!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.red)),
                        const SizedBox(height: 12),
                        OutlinedButton(key: const Key('places-retry'), onPressed: _load, child: const Text('Try again')),
                      ]),
                    ),
            )
          : ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
              _PlaceRow(icon: Icons.home_outlined, title: 'Home', place: home, onEdit: () => _add('home', existing: home), onDelete: home == null ? null : () => _delete(home)),
              _PlaceRow(icon: Icons.business_outlined, title: 'Work', place: work, onEdit: () => _add('work', existing: work), onDelete: work == null ? null : () => _delete(work)),
              for (final p in places.where((p) => p.label == 'other'))
                _PlaceRow(
                    icon: kindOfPlace(p, _kinds).icon,
                    title: p.name,
                    place: p,
                    onEdit: () => _add(kindOfPlace(p, _kinds).key, existing: p),
                    onDelete: () => _delete(p)),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                key: const Key('add-a-place'),
                onPressed: () => _add('favourite'),
                style: OutlinedButton.styleFrom(foregroundColor: AppColors.red),
                icon: const Icon(Icons.add),
                label: const Text('Add a place'),
              ),
            ]),
    );
  }

  Future<void> _delete(SavedPlace p) async {
    try {
      await AppScope.read(context).api.removePlace(p.id);
      _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }
}

class _PlaceRow extends StatelessWidget {
  const _PlaceRow({required this.icon, required this.title, required this.place, required this.onEdit, required this.onDelete});
  final IconData icon;
  final String title;
  final SavedPlace? place;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: AppCard(
          onTap: onEdit,
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(children: [
            IconTile(icon),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                // The address (a place saved without one shows just its name, never twice).
                if (place == null || place!.address != null || place!.name != title) ...[
                  const SizedBox(height: 2),
                  Text(place?.address ?? place?.name ?? 'Not set',
                      style: const TextStyle(color: AppColors.muted, fontSize: 14),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ]),
            ),
            if (onDelete != null)
              IconButton(onPressed: onDelete, color: AppColors.muted, icon: const Icon(Icons.delete_outline))
            else
              const SizedBox(width: 48, child: Icon(Icons.chevron_right, color: Color(0xFF9CA3AF))),
          ]),
        ),
      );
}

/// Add a saved place, or edit one (Google Maps style: pick what it is, name it, search or use here).
class PlaceFormScreen extends StatefulWidget {
  const PlaceFormScreen({super.key, required this.kind, this.existing, this.maps});
  final PlaceKind kind;

  /// The place being edited (null: a new place).
  final SavedPlace? existing;

  /// For tests; normally the real services.
  final MapsService? maps;

  @override
  State<PlaceFormScreen> createState() => _PlaceFormState();
}

class _PlaceFormState extends State<PlaceFormScreen> {
  late final MapsService _maps = widget.maps ?? MapsService();
  late PlaceKind _kind = widget.kind;
  late final _name = TextEditingController(text: widget.existing?.name ?? (_kind.key == 'other' ? '' : _kind.title));
  final _search = TextEditingController();
  List<PlaceResult> _results = const [];
  late PlaceResult? _picked = widget.existing == null
      ? null
      : PlaceResult(widget.existing!.name, widget.existing!.address ?? widget.existing!.name, widget.existing!.lat, widget.existing!.lng);
  String? _error;
  bool _searching = false;
  bool _searched = false;
  bool _locating = false;

  /// Search-as-you-type: waits for a short pause in typing, then searches.
  Timer? _typing;
  static const _typingPause = Duration(milliseconds: 500);
  static const _minLetters = 3;

  /// Only the newest search may show its results (an older, slower one is ignored).
  int _searchNo = 0;

  /// Where the phone last was (no prompt, no waiting): places near it are listed first.
  Position? _near;

  @override
  void initState() {
    super.initState();
    _lastKnownPlace();
  }

  Future<void> _lastKnownPlace() async {
    try {
      final p = await Geolocator.checkPermission();
      if (p != LocationPermission.always && p != LocationPermission.whileInUse) return;
      _near = await Geolocator.getLastKnownPosition();
    } catch (_) {
      // Searched across India instead.
    }
  }

  /// A result was tapped: it is the chosen place (the keyboard closes so "Save" is in view).
  void _pick(PlaceResult r) {
    FocusScope.of(context).unfocus();
    setState(() {
      _picked = r;
      _error = null;
    });
  }

  @override
  void dispose() {
    _typing?.cancel();
    _name.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onTyping(String text) {
    _typing?.cancel();
    if (text.trim().length < _minLetters) {
      _searchNo++; // a search still running for the old text is not shown
      setState(() {
        _results = const [];
        _searched = false;
        _searching = false;
      });
      return;
    }
    _typing = Timer(_typingPause, () => _find(fromTyping: true));
  }

  /// [fromTyping]: started by typing (the keyboard stays open); otherwise the arrow or Search key.
  Future<void> _find({bool fromTyping = false}) async {
    _typing?.cancel();
    final text = _search.text.trim();
    if (text.length < 2) return setState(() => _error = 'Type at least 2 letters of the place or address.');
    if (!fromTyping) FocusScope.of(context).unfocus();
    final no = ++_searchNo;
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final r = await _maps.search(text, nearLat: _near?.latitude, nearLng: _near?.longitude);
      if (mounted && no == _searchNo) setState(() => _results = r);
    } catch (_) {
      if (mounted && no == _searchNo) setState(() => _error = 'Search isn’t working. Check your internet.');
    } finally {
      if (mounted && no == _searchNo) {
        setState(() {
          _searching = false;
          _searched = true;
        });
      }
    }
  }

  Future<void> _useHere() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return setState(() => _error = 'Location is turned off on this phone. Turn it on and try again.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return setState(() => _error = 'Location is not allowed. Allow it in Settings → App Permissions.');
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)),
      );
      final address = await _maps.addressAt(pos.latitude, pos.longitude);
      if (mounted) {
        setState(() => _picked = PlaceResult(_name.text, address ?? 'My current location', pos.latitude, pos.longitude));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not get your location. Go near a window or outside and try again.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Picking another kind: the name follows it while it is still the kind's own name.
  void _setKind(PlaceKind k) {
    final old = _kind;
    setState(() {
      _kind = k;
      final text = _name.text.trim();
      if (text.isEmpty || text == old.title) _name.text = k.key == 'other' ? '' : k.title;
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return setState(() => _error = 'Enter a name.');
    if (_picked == null) return setState(() => _error = 'Search for the place or use your current location.');
    try {
      final api = AppScope.read(context).api;
      final saved = await api.savePlace(_kind.serverLabel, name, _picked!.lat, _picked!.lng, address: _picked!.address);
      if (_kind.serverLabel == 'other') await savePlaceKind(saved.id, _kind.key);
      // Edited into another place (or another kind): the old one goes.
      final old = widget.existing;
      if (old != null && old.id != saved.id) {
        try {
          await api.removePlace(old.id);
        } catch (_) {
          // Already replaced by the server.
        }
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _delete() async {
    final old = widget.existing!;
    try {
      await AppScope.read(context).api.removePlace(old.id);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit place' : 'Add place')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 6, 20, 16), children: [
            const FormLabel('What is it?'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in placeKinds)
                PillChoice(key: Key('kind-${k.key}'), label: k.title, icon: k.icon, selected: _kind.key == k.key, onSelected: (_) => _setKind(k)),
            ]),
            const FormLabel('Name'),
            TextField(key: const Key('place-name'), controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(hintText: 'Name, e.g. Gym')),
            const FormLabel('Where is it?'),
            if (_maps.canSearch)
              TextField(
                key: const Key('place-search'),
                controller: _search,
                textInputAction: TextInputAction.search,
                // One icon: places are listed while typing, so there is no arrow button (the
                // keyboard's Search key still searches at once).
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search area, place or address',
                  suffixIcon: _searching
                      ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2))
                      : null,
                ),
                onChanged: _onTyping,
                onSubmitted: (_) => _find(),
              ),
            if (_searched && _results.isEmpty && !_searching)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No places found. Try the area and city, e.g. “Sector 18, Noida”, or use your current location when you are there.',
                    style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
              ),
            if (_results.isNotEmpty && _picked == null)
              const Padding(
                padding: EdgeInsets.only(top: 8, left: 4),
                child: Text('Tap the right place:', style: TextStyle(color: AppColors.muted, fontSize: 13)),
              ),
            for (final r in _results.take(5))
              ListTile(
                key: ValueKey('place-${r.lat},${r.lng}'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(_picked == r ? Icons.check_circle : Icons.place_outlined,
                    color: _picked == r ? AppColors.green : AppColors.muted),
                title: Text(r.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                subtitle: Text(r.address, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                selected: _picked == r,
                selectedColor: AppColors.green,
                onTap: () => _pick(r),
              ),
            TextButton.icon(
              onPressed: _locating ? null : _useHere,
              icon: _locating
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.my_location, size: 20),
              label: const Text('Use my current location'),
            ),
            if (_picked != null)
              Text('Selected: ${_picked!.address}',
                  key: const Key('place-selected'), style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w600, fontSize: 14)),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 14))),
          ]),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, editing ? 0 : 16),
          child: BusyButton(label: 'Save', onPressed: _save),
        ),
        if (editing)
          SizedBox(
            height: 52,
            child: Center(
              child: TextButton(
                key: const Key('delete-place'),
                onPressed: _delete,
                child: const Text('Delete this place', style: TextStyle(color: AppColors.redDark)),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Report a problem → support ticket for the admin panel.
class ReportProblemScreen extends StatefulWidget {
  const ReportProblemScreen({super.key});

  @override
  State<ReportProblemScreen> createState() => _ReportProblemScreenState();
}

const _problemCategories = [
  ('otp', 'Login'),
  ('guardian_sms', 'Guardian SMS'),
  ('app_stopped', 'App stopped'),
  ('other', 'Other'),
];

class _ReportProblemScreenState extends State<ReportProblemScreen> {
  String _category = 'otp';
  final _message = TextEditingController();
  bool _device = true;
  String? _error;
  // Set once the report is saved: the screen then shows the confirmation instead of the form,
  // and the user leaves only when they tap the button (bug 01: it used to close at once).
  String? _sentText;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    if (text.length < 10 || text.length > 2000) return setState(() => _error = 'Write 10–2000 characters.');
    final state = AppScope.read(context);
    try {
      final info = _device ? await state.engine.deviceInfo() : const <String, dynamic>{};
      await state.api.reportProblem(_category, text, appVersion: info['appVersion'] as String?, deviceModel: info['model'] as String?);
      if (!mounted) return;
      setState(() {
        _error = null;
        _sentText = text;
      });
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Widget _sentView(BuildContext context) {
    final label = _problemCategories.firstWhere((c) => c.$1 == _category, orElse: () => _problemCategories.last).$2;
    return Column(key: const Key('report-sent'), children: [
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 24, 20, 16), children: [
          const Center(child: IconTile(Icons.check_circle_outline, color: AppColors.green, background: AppColors.greenSoft, size: 64)),
          const SizedBox(height: 16),
          const Text('Report sent', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          const Text('Thank you. Our team will reply within 1 working day.',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: AppColors.muted)),
          const SizedBox(height: 20),
          AppCard(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                const StatusPill('Received', color: AppColors.green),
              ]),
              const SizedBox(height: 8),
              Text(_sentText!, style: const TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.4)),
            ]),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('report-done'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Back to Help and support'),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Help and support')),
        body: _sentText != null ? _sentView(context) : Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const NoticeBox(text: 'In an emergency, call 112. This is not an emergency service.', icon: Icons.phone_outlined, color: AppColors.ink, background: AppColors.redSoft),
              const SizedBox(height: 18),
              const Text('Report a problem', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (value, label) in _problemCategories)
                  PillChoice(key: Key('problem-$value'), label: label, selected: _category == value, onSelected: (_) => setState(() => _category = value)),
              ]),
              const FormLabel('What is wrong?'),
              TextField(controller: _message, minLines: 4, maxLines: 8, maxLength: 2000, decoration: const InputDecoration(hintText: 'Tell us what happened', counterText: '')),
              const SizedBox(height: 14),
              AppCard(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                child: Row(children: [
                  const IconTile(Icons.description_outlined, size: 46),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Add device details', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      Text('Phone model and app version', style: TextStyle(fontSize: 14.5, color: AppColors.muted)),
                    ]),
                  ),
                  Switch(key: const Key('device-details'), value: _device, onChanged: (v) => setState(() => _device = v)),
                ]),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
            ]),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: BusyButton(label: 'Send', onPressed: _send)),
        ]),
      );
}

/// Delete account: explain → type DELETE → new OTP → deleted → Welcome.
class DeleteAccountScreen extends StatefulWidget {
  const DeleteAccountScreen({super.key, this.otp});
  final PhoneOtp? otp;

  @override
  State<DeleteAccountScreen> createState() => _DeleteAccountScreenState();
}

class _DeleteAccountScreenState extends State<DeleteAccountScreen> {
  final _typed = TextEditingController();
  final _code = TextEditingController();
  late final PhoneOtp? _otp = widget.otp ?? (firebaseReady ? PhoneOtp() : null);
  bool _codeSent = false;
  String? _error;

  Future<void> _sendCode() async {
    final state = AppScope.read(context);
    if (state.engineState.sosId != null || state.engineState.journeyId != null) {
      return setState(() => _error = 'End your SOS or journey first.');
    }
    if (_otp == null) return setState(() => _error = 'Login is not set up in this build of the app.');
    try {
      final instant = await _otp.send(state.me!.phone);
      if (instant != null) return await _delete(instant);
      setState(() => _codeSent = true);
    } on OtpError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _verify() async {
    try {
      await _delete(await _otp!.verify(_code.text.trim()));
    } on OtpError catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _delete(String idToken) async {
    final state = AppScope.read(context);
    try {
      await state.api.deleteAccount(idToken);
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      await state.accountDeleted();
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Delete my account')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('This cannot be undone.', style: TextStyle(fontSize: 17, color: AppColors.muted)),
              const SizedBox(height: 18),
              const Text('What is deleted', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              const MenuGroup(children: [
                MenuRow(icon: Icons.person_outline, title: 'Profile and photo', trailing: SizedBox.shrink()),
                MenuRow(icon: Icons.groups_outlined, title: 'Guardians and saved places', trailing: SizedBox.shrink()),
                MenuRow(icon: Icons.route_outlined, title: 'Journeys and location history', trailing: SizedBox.shrink()),
                MenuRow(icon: Icons.mic_none, title: 'Audio recordings and login', trailing: SizedBox.shrink()),
              ]),
              const SizedBox(height: 14),
              const NoticeBox(text: 'Past SOS alerts are kept without your name or number, for safety reports.', icon: Icons.description_outlined, color: AppColors.navy, background: AppColors.infoSoft),
              const SizedBox(height: 8),
              if (!_codeSent) ...[
                const FormLabel('Confirm'),
                TextField(key: const Key('delete-confirm'), controller: _typed, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Type DELETE to confirm')),
              ] else ...[
                const FormLabel('Enter the OTP we just sent to your phone.'),
                TextField(
                  controller: _code,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  decoration: const InputDecoration(hintText: '6-digit OTP'),
                ),
              ],
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: BusyButton(
              label: _codeSent ? 'Delete my account' : 'Send OTP',
              color: AppColors.red,
              onPressed: _codeSent ? _verify : (_typed.text.trim() == 'DELETE' ? _sendCode : null),
            ),
          ),
        ]),
      );
}

