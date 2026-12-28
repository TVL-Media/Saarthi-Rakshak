import 'dart:async';
import 'dart:io' show Platform;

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
import '../settings/place_kinds.dart';
import '../settings/settings_screen.dart' show PlaceFormScreen, SavedPlacesScreen;
import '../history/history_screen.dart';
import 'journey_on_screen.dart';
import 'travel_left.dart';

/// Start journey (design: "Plan Your Journey"). Every journey is shared with all accepted
/// guardians. "Reach by" defaults to Google's travel time for the chosen travel mode + 10 minutes.
class StartJourneyScreen extends StatefulWidget {
  const StartJourneyScreen({super.key, this.preset, this.initialMode, this.maps, this.embedded = false, this.onMyJourneys, this.initialQuery});

  /// Words to search for at once (from the Home mic).
  final String? initialQuery;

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
  Map<String, String> _kinds = const {};
  List<PlaceResult> _results = const [];
  bool _searching = false;
  String? _searchError;
  Place? _destination;
  RouteResult? _route;

  /// Stops on the way (between here and the destination), in the order the user drags them to.
  final _stops = <Place>[];
  static const _maxStops = 3;

  /// Routes found for each Google travel mode (WALK, DRIVE, TRANSIT): they give the time shown
  /// on every "Travelling by" icon. A missing entry means no route was found for that mode.
  final _routes = <String, RouteResult?>{};

  /// Google's travel mode [_route] was found for (DRIVE, WALK or TRANSIT).
  String _routeMode = 'DRIVE';

  /// Counts route requests, so an older answer that arrives late is ignored.
  int _routeRequest = 0;
  DateTime? _arriveBy;

  /// True once the user set "Reach by" themselves: a new route no longer changes it.
  bool _arriveByPicked = false;

  /// How the user travels (cab / auto: drive mode and the stopped check use it).
  String _mode = 'walk';

  static const _modes = {
    'walk': ('Walk', Icons.directions_walk),
    'cab': ('Car', Icons.directions_car_outlined),
    'bus': ('Public transport', Icons.directions_transit_outlined),
    'own_vehicle': ('Bike', Icons.two_wheeler),
  };

  @override
  void initState() {
    super.initState();
    _init();
    final q = widget.initialQuery;
    if (q != null && q.trim().isNotEmpty) {
      _search.text = q.trim();
      _onSearch(q.trim());
    }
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
      _mode = widget.initialMode!;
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
    unawaited(loadPlaceKinds().then((k) {
      if (mounted) setState(() => _kinds = k);
    }));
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

  /// Opens the add / edit page of a saved place, then shows the changes.
  Future<void> _editPlace([SavedPlace? place]) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PlaceFormScreen(kind: place == null ? placeKinds.last : kindOfPlace(place, _kinds), existing: place)),
    );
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

  /// Routes for the chosen destination and stops, for walking, by road and bus / metro at once, so
  /// every travel icon shows a time. "Reach by" follows the chosen mode unless the user set it.
  Future<void> _loadRoute() async {
    final place = _destination;
    if (_here == null || place == null) return;
    final request = ++_routeRequest;
    setState(() {
      _route = null;
      _routes.clear();
    });
    Future<RouteResult?> find(String mode) =>
        _maps.route(_here!.latitude, _here!.longitude, place, mode: mode, via: List.of(_stops)).catchError((_) => null);
    final found = await Future.wait([find('WALK'), find('DRIVE'), find('TRANSIT'), find('TWO_WHEELER')]);
    if (!mounted || request != _routeRequest) return;
    setState(() {
      _routes
        ..['WALK'] = found[0]
        ..['DRIVE'] = found[1]
        ..['TRANSIT'] = found[2]
        ..['TWO_WHEELER'] = found[3];
      _applyMode();
    });
  }

  /// Takes the route of the chosen travel mode out of [_routes]. Public transport and bike fall back
  /// to the road route when Google has no route for them.
  void _applyMode() {
    var mode = googleTravelMode(_mode);
    var route = _routes[mode];
    if (route == null && (mode == 'TRANSIT' || mode == 'TWO_WHEELER')) {
      mode = 'DRIVE';
      route = _routes[mode];
    }
    _route = route;
    _routeMode = mode;
    if (!_arriveByPicked) {
      final d = route?.duration ?? _guess(_mode);
      if (d != null) _arriveBy = DateTime.now().add(d + const Duration(minutes: 10));
    }
  }

  /// A rough travel time from the straight-line distance (plus 30% for roads) at an everyday speed.
  /// Null until a destination and the current location are known.
  Duration? _guess(String appMode) {
    if (_destination == null || _here == null) return null;
    var metres = 0.0;
    var lat = _here!.latitude, lng = _here!.longitude;
    for (final p in [..._stops, _destination!]) {
      metres += Geolocator.distanceBetween(lat, lng, p.lat, p.lng) * 1.3;
      lat = p.lat;
      lng = p.lng;
    }
    final kmh = switch (appMode) { 'walk' => 5.0, 'bus' => 18.0, _ => 24.0 };
    return Duration(minutes: (metres / 1000 / kmh * 60).round());
  }

  /// The time shown under a travel icon: Google's time when there is a route, else a rough guess
  /// marked with "~". Null until a destination is chosen.
  String? _etaText(String appMode) {
    if (_destination == null || _here == null) return null;
    final route = _routes[googleTravelMode(appMode)];
    if (route != null) return _shortDuration(route.duration);
    if (_routes.isEmpty) return '…';
    // A bike with no bike route of its own takes about the road time.
    if (appMode == 'own_vehicle' && _routes['DRIVE'] != null) return '~${_shortDuration(_routes['DRIVE']!.duration)}';
    final g = _guess(appMode);
    return g == null ? null : '~${_shortDuration(g)}';
  }

  Future<void> _addStop() async {
    final place = await showModalBottomSheet<Place>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _StopSheet(maps: _maps, here: _here, saved: _saved),
    );
    if (place == null || !mounted) return;
    setState(() {
      _stops.add(place);
      _arriveByPicked = false;
    });
    await _loadRoute();
  }

  void _removeStop(int index) {
    setState(() {
      _stops.removeAt(index);
      _arriveByPicked = false;
    });
    unawaited(_loadRoute());
  }

  /// Moves a stop, or the destination, in the list of stops and destination. The last one in the
  /// list is the destination, so a stop dragged to the bottom becomes the destination.
  void _moveStop(int from, int to) {
    if (from == to) return;
    final all = [..._stops, if (_destination != null) _destination!];
    all.insert(to, all.removeAt(from));
    setState(() {
      if (_destination != null) {
        _destination = all.removeLast();
        _search.text = _destination!.label;
      }
      _stops
        ..clear()
        ..addAll(all);
      _arriveByPicked = false;
    });
    unawaited(_loadRoute());
  }

  /// The cross on the destination: nothing is chosen any more, so a new one can be searched.
  void _clearDestination() {
    _routeRequest++;
    setState(() {
      _destination = null;
      _search.clear();
      _results = const [];
      _route = null;
      _routes.clear();
      _arriveBy = null;
      _arriveByPicked = false;
    });
  }

  Future<void> _loadLastMode() async {
    try {
      final last = (await SharedPreferences.getInstance()).getString('last_travel_mode');
      if (last != null && _modes.containsKey(last) && mounted && !_modePicked && last != _mode) {
        setState(() {
          _mode = last;
          _applyMode();
        });
      }
    } catch (_) {}
  }

  /// True once the user chose a mode on this screen (a late "last used" answer must not undo it).
  bool _modePicked = false;

  void _setMode(String mode) {
    _modePicked = true;
    unawaited(SharedPreferences.getInstance().then((p) => p.setString('last_travel_mode', mode)).catchError((_) => false));
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _applyMode();
    });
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
                  const _PointTile(child: BlinkingDot()),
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
            if (_stops.isNotEmpty || _destination != null)
              ReorderableListView(
                key: const Key('stops-list'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorderItem: _moveStop,
                proxyDecorator: (child, i, a) => Material(color: Colors.white, elevation: 4, child: child),
                children: [
                  // Stops A, B, C… and, last, the destination. Any of them can be dragged to any place:
                  // the one at the bottom is the destination.
                  for (final (i, stop) in [..._stops, if (_destination != null) _destination!].indexed)
                    Container(
                      key: ValueKey('stop-$i-${stop.lat}-${stop.lng}'),
                      color: Colors.white,
                      padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
                      child: Row(children: [
                        i < _stops.length
                            ? _PointTile(child: Text(String.fromCharCode(65 + i), style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)))
                            : const _PointTile(child: Icon(Icons.location_on, color: AppColors.red, size: 26)),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(i < _stops.length ? 'Stop ${i + 1}' : 'Destination', style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                            Text(stop.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                          ]),
                        ),
                        IconButton(
                          key: Key(i < _stops.length ? 'remove-stop-$i' : 'clear-destination'),
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.close, size: 20, color: AppColors.muted),
                          onPressed: () => i < _stops.length ? _removeStop(i) : _clearDestination(),
                        ),
                        ReorderableDragStartListener(
                          index: i,
                          child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_indicator, color: Color(0xFF8793A5))),
                        ),
                      ]),
                    ),
                ],
              ),
            if (_destination == null) ...[
              if (_stops.isNotEmpty) const Divider(height: 1, indent: 80, endIndent: 16, color: AppColors.line),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(children: [
                  const _PointTile(child: Icon(Icons.location_on, color: AppColors.red, size: 26)),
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
                        hintText: _maps.canSearch ? 'Where to?' : 'Pick a saved place below',
                        hintStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w400, color: Color(0xFF6B7788)),
                        enabled: _maps.canSearch,
                        suffixIcon: _searching ? const Padding(padding: EdgeInsets.all(14), child: CircularProgressIndicator(strokeWidth: 2)) : null,
                      ),
                    ),
                  ),
                ]),
              ),
            ],
            if (_saved.isNotEmpty || _maps.canSearch) ...[
              const Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.line),
              SizedBox(
                height: 54,
                child: ListView(
                  key: const Key('saved-places-row'),
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
                  children: [
                    for (final p in _saved)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _SavedChip(
                          key: Key('saved-${p.id}'),
                          icon: kindOfPlace(p, _kinds).icon,
                          name: p.name,
                          onTap: () => _choose(Place(lat: p.lat, lng: p.lng, label: p.name)),
                          onEdit: () => _editPlace(p),
                        ),
                      ),
                    _SavedChip(key: const Key('add-place-chip'), icon: Icons.add, name: 'Add', onTap: _editPlace),
                  ],
                ),
              ),
            ],
            if (_destination != null && _stops.length < _maxStops) ...[
              const Divider(height: 1, indent: 80, endIndent: 16, color: AppColors.line),
              InkWell(
                key: const Key('add-stop'),
                onTap: _addStop,
                child: const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Row(children: [
                    SizedBox(width: 50, child: Icon(Icons.add_circle_outline, color: AppColors.red, size: 24)),
                    SizedBox(width: 14),
                    Text('Add stop', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600, fontSize: 15.5)),
                  ]),
                ),
              ),
            ],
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
        Row(children: [
          const Expanded(child: Text('Travelling by', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
          Text(_modes[_mode]!.$1, key: const Key('mode-name'), style: const TextStyle(fontSize: 14, color: AppColors.muted, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          for (final e in _modes.entries)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: e.key == _modes.keys.last ? 0 : 8),
                child: _ModeChip(
                  key: Key('mode-${e.key}'),
                  icon: e.value.$2,
                  label: e.value.$1,
                  eta: _etaText(e.key),
                  selected: _mode == e.key,
                  onTap: () => _setMode(e.key),
                ),
              ),
            ),
        ]),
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
                            : _guess(_mode) != null
                                ? 'About ${_guess(_mode)!.inMinutes} min (estimate)'
                                : 'We check on you after this time',
                        key: const Key('route-estimate'),
                        style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.3),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 10),
                  Text(_arriveBy == null ? '—' : clock(_arriveBy!), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: AppColors.ink)),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: AppColors.line, width: 0.8)),
          child: InkWell(
            key: const Key('my-journeys'),
            borderRadius: BorderRadius.circular(16),
            onTap: widget.onMyJourneys ?? () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HistoryScreen())),
            child: const SizedBox(
              height: 48,
              child: Center(child: Text('My journeys', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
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
      ],
    );

    if (widget.embedded) return SafeArea(bottom: false, child: body);
    return Scaffold(appBar: AppBar(title: const Text('Plan your journey')), body: body);
  }
}

/// A saved place under the destination: tap to go there; the pencil edits it. "Add" has no pencil.
class _SavedChip extends StatelessWidget {
  const _SavedChip({super.key, required this.icon, required this.name, required this.onTap, this.onEdit});
  final IconData icon;
  final String name;
  final VoidCallback onTap;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: AppColors.line, width: 0.8)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 0, onEdit == null ? 14 : 4, 0),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 17, color: icon == Icons.add ? AppColors.red : AppColors.ink),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 110),
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: icon == Icons.add ? AppColors.red : AppColors.ink)),
                ),
              ]),
            ),
          ),
          if (onEdit != null)
            InkWell(
              key: const Key('edit-saved-place'),
              borderRadius: BorderRadius.circular(14),
              onTap: onEdit,
              child: const Padding(padding: EdgeInsets.fromLTRB(4, 8, 10, 8), child: Icon(Icons.edit_outlined, size: 16, color: AppColors.muted)),
            ),
        ]),
      );
}

/// One "Travelling by" choice: just the icon and the approximate time under it; navy when chosen.
class _ModeChip extends StatelessWidget {
  const _ModeChip({super.key, required this.icon, required this.label, required this.eta, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final String? eta;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Material(
          color: selected ? AppColors.navy : Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Container(
              height: 64,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: selected ? AppColors.navy : AppColors.line, width: 0.8),
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 24, color: selected ? Colors.white : AppColors.ink),
                const SizedBox(height: 4),
                Text(eta ?? '–',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? Colors.white : AppColors.muted)),
              ]),
            ),
          ),
        ),
      );
}

/// "34 min", "1h 27m".
String _shortDuration(Duration d) {
  final m = d.inMinutes;
  if (m < 1) return '1 min';
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '${h}h' : '${h}h ${r}m';
}

/// Bottom sheet to pick a stop: search a place or choose a saved one.
class _StopSheet extends StatefulWidget {
  const _StopSheet({required this.maps, required this.here, required this.saved});
  final MapsService maps;
  final Position? here;
  final List<SavedPlace> saved;

  @override
  State<_StopSheet> createState() => _StopSheetState();
}

class _StopSheetState extends State<_StopSheet> {
  final _text = TextEditingController();
  Timer? _debounce;
  List<PlaceResult> _results = const [];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      if (!widget.maps.canSearch || text.trim().length < 3) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        final r = await widget.maps.search(text, nearLat: widget.here?.latitude, nearLng: widget.here?.longitude);
        if (mounted) setState(() => _results = r);
      } catch (_) {
        if (mounted) setState(() => _error = 'Search isn’t working. Check your internet.');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.62,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 10),
            Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: AppColors.line, borderRadius: BorderRadius.circular(2)))),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Text('Add a stop', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            if (widget.maps.canSearch)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: TextField(
                  key: const Key('stop-search'),
                  controller: _text,
                  autofocus: true,
                  onChanged: _onChanged,
                  decoration: InputDecoration(
                    hintText: 'Search a place on the way',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _busy ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2)) : null,
                  ),
                ),
              ),
            if (_error != null) Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 0), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 16), children: [
                for (final r in _results)
                  ListTile(
                    leading: const Icon(Icons.place_outlined, color: AppColors.red),
                    title: Text(r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(r.address, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(context, Place(lat: r.lat, lng: r.lng, label: r.name)),
                  ),
                if (_results.isEmpty && widget.saved.isNotEmpty) ...[
                  const Padding(padding: EdgeInsets.fromLTRB(12, 8, 12, 4), child: Text('Saved places', style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600))),
                  for (final p in widget.saved)
                    ListTile(
                      leading: Icon(p.label == 'home' ? Icons.home_outlined : p.label == 'work' ? Icons.business : Icons.place_outlined, color: AppColors.ink),
                      title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: p.address == null ? null : Text(p.address!, maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => Navigator.pop(context, Place(lat: p.lat, lng: p.lng, label: p.name)),
                    ),
                ],
              ]),
            ),
          ]),
        ),
      );
}


/// The round tile at the left of a point on the route (current location, stops A B C, destination).
class _PointTile extends StatelessWidget {
  const _PointTile({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: 50,
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.redSoft, borderRadius: BorderRadius.circular(16)),
        child: child,
      );
}

/// "You are here": a blue dot with a soft ring that blinks (as in Google Maps). It stands still
/// under `flutter test`, so tests that wait for animations to end do not wait forever.
class BlinkingDot extends StatefulWidget {
  const BlinkingDot({super.key});

  @override
  State<BlinkingDot> createState() => _BlinkingDotState();
}

class _BlinkingDotState extends State<BlinkingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void initState() {
    super.initState();
    if (!Platform.environment.containsKey('FLUTTER_TEST')) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => SizedBox(
          width: 30,
          height: 30,
          child: Stack(alignment: Alignment.center, children: [
            Container(
              width: 16 + 14 * _c.value,
              height: 16 + 14 * _c.value,
              decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF1A73E8).withValues(alpha: 0.28 * (1 - _c.value))),
            ),
            Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF1A73E8),
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 3)],
              ),
            ),
          ]),
        ),
      );
}
