import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../api/maps_service.dart';
import '../../api/models.dart';

/// How long the rest of the journey takes from where the user is now. It goes down only when they
/// move towards the destination, never with the clock: standing still keeps it the same.
/// (Late arrival is checked separately, against the "reach by" time the guardians know.)
class TravelLeft {
  TravelLeft(Journey j, {Duration? planned})
      : _dest = (j.destination.lat, j.destination.lng),
        _route = j.route == null ? const [] : decodePolyline(j.route!) {
    _along = [0];
    for (var i = 1; i < _route.length; i++) {
      _along.add(_along.last + _metres(_route[i - 1], _route[i]));
    }
    // Google's travel time for this route; without it, a usual city speed for the travel mode.
    _speed = planned != null && planned.inSeconds > 0 && _along.last > 0
        ? _along.last / planned.inSeconds
        : (j.mode == 'walk' ? 4.8 : 20) / 3.6;
  }

  final (double, double) _dest;
  final List<(double, double)> _route;
  late final List<double> _along; // metres from the start to each route point
  late final double _speed; // metres per second

  double _progress = 0; // metres along the route
  double? _left; // metres still to go, as shown

  /// GPS of a phone lying still moves by itself: smaller changes than this are not movement.
  static const _noiseM = 60.0;

  /// New position. [stopped]: the engine says the user is not moving.
  void update(double lat, double lng, {bool stopped = false}) {
    if (stopped && _left != null) return;
    final left = _metresLeft((lat, lng));
    if (_left == null || (left - _left!).abs() >= _noiseM || left < _noiseM) _left = left;
  }

  /// Null until the first position.
  Duration? get left => _left == null ? null : Duration(seconds: (_left! / _speed).round());

  double _metresLeft((double, double) p) {
    if (_route.length < 2) return _metres(p, _dest) * 1.4; // roads are longer than a straight line
    // The nearest places on the route. Where it passes the same spot twice (there and back), the one
    // closest to the progress so far counts.
    final spots = <(double off, double along)>[];
    for (var i = 1; i < _route.length; i++) {
      final (off, part) = _toSegment(p, _route[i - 1], _route[i]);
      spots.add((off, _along[i - 1] + part * (_along[i] - _along[i - 1])));
    }
    final nearest = spots.map((s) => s.$1).reduce(min);
    final best = spots
        .where((s) => s.$1 <= nearest + _noiseM)
        .reduce((a, b) => (a.$2 - _progress).abs() <= (b.$2 - _progress).abs() ? a : b);
    _progress = best.$2;
    final wayBack = best.$1 > _noiseM ? best.$1 * 1.4 : 0.0; // off the route: back to it first
    return _along.last - best.$2 + wayBack;
  }

  static const _mPerDegree = 111320.0;

  static double _metres((double, double) a, (double, double) b) {
    final x = (b.$2 - a.$2) * cos((a.$1 + b.$1) / 2 * pi / 180);
    final y = b.$1 - a.$1;
    return sqrt(x * x + y * y) * _mPerDegree;
  }

  /// Distance to the segment and how far along it (0–1).
  static (double, double) _toSegment((double, double) p, (double, double) a, (double, double) b) {
    final k = cos(a.$1 * pi / 180);
    final bx = (b.$2 - a.$2) * k, by = b.$1 - a.$1;
    final px = (p.$2 - a.$2) * k, py = p.$1 - a.$1;
    final len = bx * bx + by * by;
    final t = len == 0 ? 0.0 : ((px * bx + py * by) / len).clamp(0.0, 1.0);
    final dx = px - t * bx, dy = py - t * by;
    return (sqrt(dx * dx + dy * dy) * _mPerDegree, t);
  }
}

/// Google's travel time of the running journey, kept on the phone for the Journey on screen.
const _plannedKey = 'journey_travel_time';

Future<void> savePlannedTravel(String journeyId, Duration travel) async =>
    (await SharedPreferences.getInstance()).setStringList(_plannedKey, [journeyId, '${travel.inSeconds}']);

Future<Duration?> plannedTravel(String journeyId) async {
  final v = (await SharedPreferences.getInstance()).getStringList(_plannedKey);
  if (v == null || v.length != 2 || v[0] != journeyId) return null;
  return Duration(seconds: int.tryParse(v[1]) ?? 0);
}
