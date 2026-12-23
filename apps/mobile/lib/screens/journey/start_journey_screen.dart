import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/maps_service.dart';
import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../guardians/guardians_screen.dart';
import '../settings/settings_screen.dart' show SavedPlacesScreen;
import '../history/history_screen.dart';
import 'journey_on_screen.dart';
import 'travel_left.dart';

/// Start journey (design: "Plan Your Journey"). Every journey is shared with all accepted
/// guardians. "Reach by" defaults to Google's travel time for the chosen travel mode + 10 minutes.
class StartJourneyScreen extends StatefulWidget {
  const StartJourneyScreen({super.key, this.preset, this.initialMode, this.maps, this.embedded = false, this.onMyJourneys});

  /// Travel mode picked from Home (cab, walk...). Otherwise the last one used is selected.
  final String? initialMode;
  final SavedPlace? preset;

  /// Shown as the Journey tab: a big title instead of the app bar with the back button.
  final bool embedded;

  /// Opens "My journeys" (the Journey tab keeps it one tap away).
  final VoidCallback? onMyJourneys;

  /// For tests; normally the real Google services.
  final MapsService? maps;

  @override
  State<StartJourneyScreen> createState() => _StartJourneyScreenState();
}

class _StartJourneyScreenState extends State<StartJourneyScreen> {
  late final MapsService _maps = widget.maps ?? MapsService();
  final _search = TextEditingController();
  Timer? _debounce;
  Position? _here;

  /// The address at [_here], so the user sees which location was found.
  String? _hereAddress;

  /// Why there is no location yet: null while looking, else a short message.
  String? _hereProblem;
  bool _hereNeedsSettings = false;
  List<SavedPlace> _saved = const [];
  List<PlaceResult> _results = const [];
  bool _searching = false;
  String? _searchError;
  Place? _destination;
  RouteResult? _route;

  /// Google's travel mode [_route] was found for (DRIVE, WALK or TRANSIT).
  String _routeMode = 'DRIVE';

  /// Counts route requests, so an older answer that arrives late is ignored.
  int _routeRequest = 0;
  DateTime? _arriveBy;

  /// True once the user set "Reach by" themselves: a new route no longer changes it.
  bool _arriveByPicked = false;

  /// How the user travels (cab / auto: drive mode and the stopped check use it).
  String? _mode;

  static const _modes = {
    'walk': ('Walk', Icons.directions_walk),
    'cab': ('Cab', Icons.local_taxi_outlined),
    'auto': ('Auto', Icons.electric_rickshaw_outlined),
    'bus': ('Bus / Metro', Icons.directions_bus_outlined),
    'own_vehicle': ('Own vehicle', Icons.two_wheeler_outlined),
  };

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    // The travel mode: the one asked for, else the last one used (loaded on the side).
    if (widget.initialMode != null && _modes.containsKey(widget.initialMode)) {
      _mode = widget.initialMode;
    } else {
      unawaited(_loadLastMode());
    }
    await _loadSaved();
    await _findHere();
    if (widget.preset != null) {
      await _choose(Place(lat: widget.preset!.lat, lng: widget.preset!.lng, label: widget.preset!.name));
    }
    if (mounted) setState(() {});
  }

  Future<void> _loadSaved() async {
    try {
      _saved = await AppScope.read(context).api.places();
    } catch (_) {}
  }

  /// Current location: asks for permission if needed, says what is wrong, can be tried again.
  Future<void> _findHere() async {
    setState(() {
      _hereProblem = null;
      _hereNeedsSettings = false;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _noHere('Location is turned off on this phone. Turn it on, then tap to try again.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return _noHere('Location is not allowed for Sarthi Rakshak.', settings: true);
      }
      // A recent known position shows at once; then a fresh one.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && mounted) setState(() => _here = last);
      final fresh = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 25)),
      );
      if (mounted) setState(() => _here = fresh);
      final address = await _maps.addressAt(fresh.latitude, fresh.longitude);
      if (mounted) setState(() => _hereAddress = address);
    } catch (_) {
      if (_here == null) _noHere('Could not find your location yet. Go near a window or outside, then tap to try again.');
    }
  }

  void _noHere(String problem, {bool settings = false}) {
    if (!mounted) return;
    setState(() {
      _hereProblem = problem;
      _hereNeedsSettings = settings;
    });
  }

  Future<void> _addPlace() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SavedPlacesScreen()));
    await _loadSaved();
    if (mounted) setState(() {});
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      if (!_maps.canSearch) return;
      setState(() {
        _searching = true;
        _searchError = null;
      });
      try {
        final r = await _maps.search(text, nearLat: _here?.latitude, nearLng: _here?.longitude);
        if (mounted) setState(() => _results = r);
      } catch (_) {
        if (mounted) setState(() => _searchError = 'Search isn’t working. Check your internet.');
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  Future<void> _choose(Place place) async {
    setState(() {
      _destination = place;
      _results = const [];
      _search.text = place.label;
      _route = null;
      _arriveBy = DateTime.now().add(const Duration(minutes: 40));
      _arriveByPicked = false;
    });
    FocusScope.of(context).unfocus();
    await _loadRoute();
  }

  /// The route for the chosen destination and travel mode; "Reach by" follows it unless the user
  /// set the time. Bus / metro falls back to the road route when Google has no transit route.
  Future<void> _loadRoute() async {
    final place = _destination;
    if (_here == null || place == null) return;
    final request = ++_routeRequest;
    setState(() => _route = null);
    Future<RouteResult?> find(String mode) =>
        _maps.route(_here!.latitude, _here!.longitude, place, mode: mode).catchError((_) => null);
    var mode = googleTravelMode(_mode);
    var route = await find(mode);
    if (route == null && mode == 'TRANSIT') {
      mode = 'DRIVE';
      route = await find(mode);
    }
    if (!mounted || request != _routeRequest) return;
    setState(() {
      _route = route;
      _routeMode = mode;
      if (route != null && !_arriveByPicked) {
        _arriveBy = DateTime.now().add(route.duration + const Duration(minutes: 10));
      }
    });
  }

  Future<void> _loadLastMode() async {
    try {
      final last = (await SharedPreferences.getInstance()).getString('last_travel_mode');
      if (last != null && _modes.containsKey(last) && mounted && _mode == null) setState(() => _mode = last);
    } catch (_) {}
  }

  void _setMode(String? mode) {
    setState(() => _mode = mode);
    unawaited(_loadRoute());
  }

  /// Opens Guardians (where a pending invite can be shared), then reloads them: a guardian may
  /// have accepted meanwhile.
  Future<void> _openGuardians() async {
    final state = AppScope.read(context);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const GuardiansScreen()));
    try {
      await state.refreshGuardians();
    } catch (_) {
      // The list stays as it was; the Guardians screen already showed any error.
    }
    if (mounted) setState(() {});
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final initial = _arriveBy ?? now.add(const Duration(minutes: 40));
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (t == null) return;
    var picked = DateTime(now.year, now.month, now.day, t.hour, t.minute);
    if (picked.isBefore(now)) picked = picked.add(const Duration(days: 1));
    final ahead = picked.difference(now);
    if (ahead < const Duration(minutes: 5) || ahead > const Duration(hours: 12)) {
      if (mounted) showInfo(context, 'Choose a time within the next 12 hours (at least 5 minutes from now).');
      return;
    }
    setState(() {
      _arriveBy = picked;
      _arriveByPicked = true;
    });
  }

  Future<void> _start() async {
    final state = AppScope.read(context);
    final dest = _destination!;
    try {
      final journey = await state.api
          .startJourney(state.newId(), dest, _arriveBy!, _route?.polyline.isEmpty ?? true ? null : _route!.polyline, mode: _mode);
      if (_mode != null) unawaited(SharedPreferences.getInstance().then((p) => p.setString('last_travel_mode', _mode!)));
      if (_route != null) await savePlannedTravel(journey.id, _route!.duration);
      await state.engine.startJourney(journey: journey, rules: state.me?.rules ?? const {});
      if (!mounted) return;
      final route = MaterialPageRoute<void>(builder: (_) => JourneyOnScreen(journeyId: journey.id));
      // Inside the Journey tab this screen is part of the home shell: replacing it would remove the
      // whole app (and "Back to home" would have nowhere to go).
      if (widget.embedded) {
        unawaited(Navigator.push(context, route));
      } else {
        Navigator.pushReplacement(context, route);
      }
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final accepted = state.guardians.where((g) => g.status == 'accepted').length;
    final canStart = _destination != null && _arriveBy != null && accepted > 0;
    final followers = state.guardians.where((g) => g.status == 'accepted').map((g) => g.name.split(' ').first).toList();

    final body = ListView(
      padding: EdgeInsets.fromLTRB(20, widget.embedded ? 12 : 8, 20, 24),
      children: [
        if (widget.embedded) const TabHeader('Plan your journey', subtitle: 'Your guardians can follow you until you arrive.'),
        if (!widget.embedded)
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Text('Your guardians can follow you until you arrive.',
                style: TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
          ),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            InkWell(
              onTap: _hereProblem == null ? null : (_hereNeedsSettings ? openAppSettings : _findHere),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const IconTile(Icons.location_on_outlined, size: 50),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Current location', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                      const SizedBox(height: 2),
                      if (_here != null && _hereAddress != null)
                        Text(_hereAddress!,
                            key: const Key('here-address'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(height: 1.3, fontSize: 15, color: AppColors.muted)),
                      Text(
                        _here != null
                            ? '${_hereAddress == null ? '${_here!.latitude.toStringAsFixed(5)}, ${_here!.longitude.toStringAsFixed(5)} · ' : ''}'
                                'accurate to ${_here!.accuracy.round()} m'
                            : _hereProblem ?? 'Finding your location…',
                        style: TextStyle(
                            fontSize: 14, color: _here == null && _hereProblem != null ? AppColors.red : AppColors.muted),
                      ),
                      if (_here == null && _hereProblem != null)
                        Text(_hereNeedsSettings ? 'Tap to open App permissions' : 'Tap to try again',
                            style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ]),
              ),
            ),
            const Divider(height: 1, indent: 80, endIndent: 16, color: AppColors.line),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(children: [
                const IconTile(Icons.flag_outlined, size: 50),
                const SizedBox(width: 14),
                Expanded(
                  child: TextField(
                    controller: _search,
                    onChanged: _onSearch,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    decoration: InputDecoration(
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                      hintText: _maps.canSearch ? 'Where to? Area, place or address' : 'Pick a saved place below',
                      hintStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: Color(0xFF6B7788)),
                      enabled: _maps.canSearch,
                      suffixIcon: _searching
                          ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ),
        if (_searchError != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_searchError!, style: const TextStyle(color: AppColors.red))),
        if (_results.isNotEmpty) ...[
          const SizedBox(height: 10),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (final r in _results)
                ListTile(
                  leading: const Icon(Icons.place_outlined, color: AppColors.red),
                  title: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(r.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => _choose(Place(lat: r.lat, lng: r.lng, label: r.name)),
                ),
            ]),
          ),
        ] else if (_search.text.length > 2 && !_searching && _destination == null && _maps.canSearch)
          const Padding(padding: EdgeInsets.only(top: 8), child: Text('No places found', style: TextStyle(color: AppColors.muted))),
        const SizedBox(height: 22),
        const Text('Travelling by', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        SizedBox(
          height: 92,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (final e in _modes.entries)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _ModeTile(
                  key: Key('mode-${e.key}'),
                  icon: e.value.$2,
                  label: e.value.$1,
                  selected: _mode == e.key,
                  onTap: () => _setMode(_mode == e.key ? null : e.key),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 14),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            InkWell(
              onTap: _destination == null ? null : _pickTime,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(children: [
                  const IconTile(Icons.schedule, size: 50),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Reach by', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                      Text(
                        _route != null
                            ? 'About ${_route!.duration.inMinutes} min · ${(_route!.distanceM / 1000).toStringAsFixed(1)} km '
                                '${travelModeWords(_routeMode)}'
                            : 'We check on you after this time',
                        key: const Key('route-estimate'),
                        style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.3),
                      ),
                    ]),
                  ),
                  Text(_arriveBy == null ? '—' : clock(_arriveBy!), style: const TextStyle(fontSize: 17, color: AppColors.ink)),
                  const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                ]),
              ),
            ),
            const Divider(height: 1, indent: 80, endIndent: 16, color: AppColors.line),
            InkWell(
              onTap: _openGuardians,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                child: Row(children: [
                  const IconTile(Icons.group_outlined, size: 50),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Guardians following', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                      Text(
                        followers.isEmpty
                            ? 'No guardian has accepted yet'
                            : followers.length == 1
                                ? followers.first
                                : '${followers.take(followers.length - 1).join(', ')} and ${followers.last}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 14.5),
                      ),
                    ]),
                  ),
                  const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                ]),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        BusyButton(label: 'Start journey', onPressed: canStart ? _start : null),
        if (accepted == 0) ...[
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('At least one guardian must accept your invite first.', style: TextStyle(color: AppColors.red)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('share-invite'),
              onPressed: _openGuardians,
              icon: const Icon(Icons.share_outlined, size: 18),
              label: const Text('Share invite link'),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            key: const Key('my-journeys'),
            borderRadius: BorderRadius.circular(24),
            onTap: widget.onMyJourneys ?? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HistoryScreen())),
            child: const SizedBox(
              height: 62,
              child: Center(child: Text('My journeys', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (_saved.isEmpty && !_maps.canSearch)
          AppCard(
            color: AppColors.amberSoft,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('No saved places yet',
                  style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w700, fontSize: 16)),
              const SizedBox(height: 4),
              const Text(
                'Place search is not available in this test build. Save places you go to (Home, Office…): '
                'when you are there, open Saved places and tap “Use my current location”.',
                style: TextStyle(color: AppColors.ink),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('add-place'),
                onPressed: _addPlace,
                icon: const Icon(Icons.add_location_alt_outlined),
                label: const Text('Add a saved place'),
              ),
            ]),
          ),
        if (_saved.isNotEmpty) ...[
          const Text('Saved places', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          MenuGroup(children: [
            for (final p in _saved)
              MenuRow(
                icon: p.label == 'home' ? Icons.home_outlined : p.label == 'work' ? Icons.business : Icons.place_outlined,
                title: p.name,
                subtitle: p.address,
                onTap: () => _choose(Place(lat: p.lat, lng: p.lng, label: p.name)),
              ),
          ]),
        ],
      ],
    );

    if (widget.embedded) return SafeArea(bottom: false, child: body);
    return Scaffold(appBar: AppBar(title: const Text('Plan your journey')), body: body);
  }
}

/// One "Travelling by" tile: navy when chosen.
class _ModeTile extends StatelessWidget {
  const _ModeTile({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: selected ? AppColors.navy : Colors.white,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: SizedBox(
            width: 82,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 26, color: selected ? Colors.white : AppColors.ink),
              const SizedBox(height: 8),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, fontWeight: selected ? FontWeight.w700 : FontWeight.w400, color: selected ? Colors.white : AppColors.ink)),
            ]),
          ),
        ),
      );
}
