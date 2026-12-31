import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../api/api_client.dart';
import '../../api/maps_service.dart';
import '../../api/models.dart';
import '../../config.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../home/shell.dart';
import 'checkin_screen.dart';
import 'journey_complete_screen.dart';
import 'travel_left.dart';
import '../../widgets/journey_bar.dart' show countScreen, journeyScreensOpen;

/// Journey on (design frame 10, without the "Safety score": Phase 1 has no score).
class JourneyOnScreen extends StatefulWidget {
  const JourneyOnScreen({super.key, required this.journeyId});
  final String journeyId;

  @override
  State<JourneyOnScreen> createState() => _JourneyOnScreenState();
}

class _JourneyOnScreenState extends State<JourneyOnScreen> {
  Journey? _journey;
  TravelLeft? _travel;
  GoogleMapController? _map;
  Timer? _tick;
  bool _previewOpen = false;

  /// "Preview check-in" (test builds): opens the screen here, every time. Nothing is sent and the
  /// engine is not told, so real check-ins are never quieted.
  Future<void> _previewCheckin(String journeyId) async {
    if (_previewOpen) return;
    _previewOpen = true;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => CheckinScreen(checkinId: null, reason: 'stopped', journeyId: journeyId, preview: true),
    ));
    _previewOpen = false;
  }

  @override
  void initState() {
    super.initState();
    countScreen(journeyScreensOpen, 1);
    _load();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) => setState(() {}));
  }

  @override
  void dispose() {
    countScreen(journeyScreensOpen, -1);
    _tick?.cancel();
    _map?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await AppScope.read(context).api.journey(widget.journeyId);
      final planned = await plannedTravel(j.id);
      if (!mounted) return;
      setState(() {
        _journey = j;
        _travel = TravelLeft(j, planned: planned);
      });
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _end({required bool arrived}) async {
    final state = AppScope.read(context);
    final ok = arrived ||
        await confirm(context, 'End journey?', 'Your guardians will be told you ended the journey (not that you arrived).', yes: 'End journey');
    if (!ok) return;
    try {
      final j = await state.api.endJourney(widget.journeyId, arrived: arrived);
      await state.engine.stopJourney();
      if (!mounted) return;
      if (arrived) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => JourneyCompleteScreen(journey: j)));
      } else {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engineState;
    final j = _journey;
    if (engine.lastLat != null && engine.lastLng != null && engine.journeyId == widget.journeyId) {
      _travel?.update(engine.lastLat!, engine.lastLng!, stopped: engine.journeyStatus == 'stopped');
    }
    final left = _travel?.left;
    // Shown once the rest of the way no longer fits before the planned time.
    final arrival = DateTime.now().add(left ?? Duration.zero);
    final delayed = j != null && left != null && arrival.isAfter(j.expectedArrivalAt.add(const Duration(minutes: 1)));
    final accepted = state.guardians.where((g) => g.status == 'accepted').toList();
    final (statusText, statusColor) = switch (engine.journeyStatus) {
      'stopped' => ('Stopped', AppColors.amber),
      'off_route' => ('Off route', AppColors.amber),
      'late' => ('Running late', AppColors.red),
      _ => ('On route', AppColors.green),
    };

    final names = accepted.map((g) => g.name.split(' ').first).toList();
    final following = names.isEmpty
        ? 'No guardian is following yet.'
        : names.length == 1
            ? '${names.first} is following.'
            : '${names.take(names.length - 1).join(', ')} and ${names.last} are following.';
    String togo = '—';
    if (j != null && engine.lastLat != null && engine.lastLng != null) {
      final m = Geolocator.distanceBetween(engine.lastLat!, engine.lastLng!, j.destination.lat, j.destination.lng);
      togo = (m / 1000).toStringAsFixed(m < 10000 ? 1 : 0);
    }

    return Scaffold(
      body: j == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(children: [
              Positioned.fill(child: _mapOrFallback(j, engine.lastLat, engine.lastLng)),
              // Back: leaves this screen. The journey keeps running; a small bar on the main
              // screens opens it again.
              Positioned(
                top: MediaQuery.paddingOf(context).top + 10,
                right: 16,
                child: Material(
                  color: Colors.white,
                  shape: const CircleBorder(),
                  elevation: 2,
                  child: InkWell(
                    key: const Key('journey-back'),
                    customBorder: const CircleBorder(),
                    onTap: () => Navigator.maybePop(context),
                    child: const SizedBox(width: 40, height: 40, child: Icon(Icons.arrow_back, size: 22, color: AppColors.ink)),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  decoration: const BoxDecoration(
                    color: AppColors.cream,
                    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        const Expanded(
                          child: Text('Journey in progress', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                        ),
                        StatusPill(statusText, color: statusColor),
                      ]),
                      const SizedBox(height: 10),
                      Text('To ${j.destination.label}. $following',
                          style: const TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.3)),
                      const SizedBox(height: 12),
                      AppCard(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: IntrinsicHeight(
                          child: Row(children: [
                            _Fact(value: _left(left), title: 'Left'),
                            const VerticalDivider(width: 1, color: AppColors.line),
                            _Fact(value: '$togo km', title: 'To go'),
                            const VerticalDivider(width: 1, color: AppColors.line),
                            _Fact(value: delayed ? 'About ${clock(arrival)}' : 'By ${clock(j.expectedArrivalAt)}', title: 'Reach'),
                          ]),
                        ),
                      ),
                      if (!engine.online)
                        const Padding(
                          padding: EdgeInsets.only(top: 10),
                          child: Text('No internet. Your location is saved and sent when you are back online.',
                              style: TextStyle(color: AppColors.amber, fontWeight: FontWeight.w600, fontSize: 13.5)),
                        ),
                      const SizedBox(height: 12),
                      Row(children: [
                        Expanded(
                          child: BusyButton(label: 'I reached safely', color: AppColors.green, onPressed: () => _end(arrived: true)),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Material(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              key: const Key('end-journey'),
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => _end(arrived: false),
                              child: const SizedBox(
                                height: 50,
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('End journey', maxLines: 1, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      FilledButton(
                        key: const Key('journey-sos'),
                        onPressed: () => openSos(context, trigger: 'button', journeyId: j.id),
                        child: const Text('SOS'),
                      ),
                      // For test builds only: a real check-in comes from the safety engine.
                      if (AppConfig.devLogin)
                        TextButton(
                            key: const Key('preview-checkin'),
                            onPressed: () => _previewCheckin(j.id),
                            child: const Text('Preview check-in')),
                    ]),
                  ),
                ),
              ),
            ]),
    );
  }

  /// Travel time from here, not a countdown: it stays the same while the user does not move.
  String _left(Duration? left) {
    if (left == null) return '—';
    final m = (left.inSeconds / 60).ceil();
    if (m < 1) return 'Arriving';
    return m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min';
  }

  Widget _mapOrFallback(Journey j, double? lat, double? lng) {
    if (AppConfig.mapsApiKey.isEmpty) {
      return Container(
        color: const Color(0xFF1E232B),
        alignment: Alignment.topCenter,
        padding: const EdgeInsets.fromLTRB(32, 130, 32, 32),
        child: Text(
          lat == null ? 'Waiting for your location…' : 'You: ${lat.toStringAsFixed(5)}, ${lng!.toStringAsFixed(5)}\n(map not available in this build)',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
      );
    }
    final dest = LatLng(j.destination.lat, j.destination.lng);
    final route = j.route == null ? const <LatLng>[] : decodePolyline(j.route!).map((p) => LatLng(p.$1, p.$2)).toList();
    return GoogleMap(
      initialCameraPosition: CameraPosition(target: lat == null ? dest : LatLng(lat, lng!), zoom: 14),
      myLocationEnabled: true,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      padding: const EdgeInsets.only(top: 60, bottom: 380),
      onMapCreated: (c) => _map = c,
      markers: {Marker(markerId: const MarkerId('dest'), position: dest, infoWindow: InfoWindow(title: j.destination.label))},
      polylines: {
        if (route.isNotEmpty) Polyline(polylineId: const PolylineId('route'), points: route, color: AppColors.red, width: 5),
      },
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.title, required this.value});
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(children: [
            // One line each: a long value ("About 8:00 pm") shrinks to fit its box.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            ),
            const SizedBox(height: 3),
            Text(title, maxLines: 1, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          ]),
        ),
      );
}
