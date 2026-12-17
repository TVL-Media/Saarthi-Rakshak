import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/engine/engine.dart';
import 'package:sarthi_rakshak/screens/journey/journey_on_screen.dart';
import 'package:sarthi_rakshak/screens/journey/travel_left.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _encode(List<(double, double)> points) {
  final out = StringBuffer();
  var lat = 0, lng = 0;
  void put(int v) {
    var n = v < 0 ? ~(v << 1) : v << 1;
    while (n >= 0x20) {
      out.writeCharCode((0x20 | (n & 0x1f)) + 63);
      n >>= 5;
    }
    out.writeCharCode(n + 63);
  }

  for (final (a, b) in points) {
    final x = (a * 1e5).round(), y = (b * 1e5).round();
    put(x - lat);
    put(y - lng);
    lat = x;
    lng = y;
  }
  return out.toString();
}

/// "Time is continuously reducing when I am not moving at all."
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // About 2.2 km north; 10 minutes.
  Map<String, dynamic> json({List<(double, double)>? route, DateTime? by}) => {
        'id': 'j1', 'status': 'active', 'mode': 'cab',
        'destination': {'lat': 28.52, 'lng': 77.37, 'label': 'Sector 132'},
        'expectedArrivalAt': (by ?? DateTime.now().add(const Duration(minutes: 20))).toUtc().toIso8601String(),
        'startedAt': DateTime.now().toUtc().toIso8601String(), 'endedAt': null,
        'openCheckin': null, 'checkinsPausedUntil': null,
        'route': _encode(route ?? [(28.50, 77.37), (28.51, 77.37), (28.52, 77.37)]),
      };
  const ten = Duration(minutes: 10);

  test('goes down with the distance, not with GPS drift', () {
    final t = TravelLeft(Journey.fromJson(json()), planned: ten);
    expect(t.left, isNull);
    t.update(28.50, 77.37);
    expect(t.left!.inSeconds, closeTo(600, 2));
    for (final d in [0.0003, -0.0002, 0.0004, 0.0001]) {
      t.update(28.50 + d, 77.37 + d / 2);
      expect(t.left!.inSeconds, closeTo(600, 2));
    }
    t.update(28.51, 77.37);
    expect(t.left!.inSeconds, closeTo(300, 2));
    t.update(28.513, 77.37, stopped: true); // a jump while the engine says "stopped"
    expect(t.left!.inSeconds, closeTo(300, 2));
    t.update(28.52, 77.37);
    expect(t.left!.inSeconds, lessThan(5));
  });

  test('a route that comes back past the start does not begin at its end', () {
    final t = TravelLeft(Journey.fromJson(json(route: [(28.50, 77.37), (28.52, 77.37), (28.52, 77.3702), (28.5005, 77.3702)])), planned: ten);
    t.update(28.5005, 77.3701);
    expect(t.left!.inSeconds, greaterThan(540));
  });

  test('without a route or travel time it uses the distance and a usual speed', () {
    final t = TravelLeft(Journey.fromJson({...json(), 'route': null}))..update(28.50, 77.37);
    expect(t.left!.inMinutes, inInclusiveRange(8, 11));
  });

  testWidgets('Journey on: standing still past the planned time keeps the time left and shows the new arrival', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await savePlannedTravel('j1', ten);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async => null);
    final state = AppState(
      api: ApiClient(
        baseUrl: 'http://server',
        client: MockClient((r) async => http.Response(jsonEncode(json(by: DateTime.now().add(const Duration(minutes: 2)))), 200,
            headers: {'content-type': 'application/json'})),
      )..token = 't',
    );
    void at(double lat, String status) => state.handleEngineEvent(
        EngineEvent('state', {'mode': 'journey', 'journeyId': 'j1', 'journeyStatus': status, 'lastLat': lat, 'lastLng': 77.37}));
    at(28.50, 'on_route');
    await tester.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const JourneyOnScreen(journeyId: 'j1'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('10 min'), findsOneWidget);
    expect(find.textContaining('now about'), findsOneWidget);
    at(28.5004, 'stopped');
    await tester.pump(const Duration(minutes: 5));
    expect(find.text('10 min'), findsOneWidget);
    at(28.51, 'on_route');
    await tester.pump();
    expect(find.text('5 min'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
