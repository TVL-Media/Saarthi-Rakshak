import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/history/history_screen.dart';
import 'package:sarthi_rakshak/screens/sos/sos_photos.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

import 'api_client_test.dart' as fixtures;
import 'community_report_test.dart' show onePixel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late List<MethodCall> engineCalls;
  late int cameraStatus; // 1 = granted, 0 = denied

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('sosphotos');
    addTearDown(() => tmp.deleteSync(recursive: true));
    engineCalls = [];
    cameraStatus = 1;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => tmp.path);
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: cameraStatus} : cameraStatus);
    m.setMockMethodCallHandler(const MethodChannel('sarthi/engine'), (c) async {
      engineCalls.add(c);
      return null;
    });
  });

  final item = {
    'type': 'sos', 'id': 's1', 'status': 'ended', 'isTest': false, 'trigger': 'button', 'destinationLabel': null,
    'startedAt': '2026-12-17T05:00:00Z', 'endedAt': '2026-12-17T05:10:00Z',
  };

  Widget host(Widget child) => AppScope(
        state: AppState(
          api: ApiClient(
            baseUrl: 'http://server',
            client: MockClient((r) async => http.Response(jsonEncode({'item': item, 'timeline': <dynamic>[], 'clips': <dynamic>[]}), 200)),
          )..token = 't',
        )..me = Me.fromJson(fixtures.me),
        child: MaterialApp(theme: buildTheme(), home: child),
      );

  void savePhoto(String name) {
    final user = Me.fromJson(fixtures.me).id;
    File('${tmp.path}/sos_media/$user/s1/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync(base64Decode(onePixel));
  }

  testWidgets('History shows the photos of an SOS, opens one and offers to save them', (t) async {
    savePhoto('back_a.jpg');
    savePhoto('front_b.jpg');
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(host(HistoryDetailScreen(item: HistoryItem.fromJson(item))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));

    expect(find.byKey(const Key('sos-photo-0')), findsOneWidget);
    expect(find.byKey(const Key('sos-photo-1')), findsOneWidget);
    expect(find.byKey(const Key('sos-to-vault')), findsOneWidget);
    expect(find.byKey(const Key('sos-photos-again')), findsNothing); // the SOS is over
    expect(engineCalls.where((c) => c.method == 'takeSosPhotos'), isEmpty);

    await t.tap(find.byKey(const Key('sos-photo-0')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('During an SOS the engine is asked for photos, and new ones appear', (t) async {
    await t.pumpWidget(host(const Scaffold(body: SosPhotos(sosId: 's1', active: true))));
    await t.pump();
    await t.pump();
    final asked = engineCalls.singleWhere((c) => c.method == 'takeSosPhotos');
    expect((asked.arguments as Map)['manual'], isFalse);
    expect(find.text('Taking photos…'), findsOneWidget);

    savePhoto('back_a.jpg');
    savePhoto('front_b.jpg');
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.byKey(const Key('sos-photo-1')), findsOneWidget);

    await t.tap(find.byKey(const Key('sos-photos-again')));
    await t.pump();
    expect((engineCalls.last.arguments as Map)['manual'], isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('No camera permission: says so and does not ask the engine', (t) async {
    cameraStatus = 0;
    await t.pumpWidget(host(const Scaffold(body: SosPhotos(sosId: 's1', active: true))));
    await t.pump();
    await t.pump();
    expect(find.textContaining('The camera is not allowed'), findsOneWidget);
    expect(engineCalls.where((c) => c.method == 'takeSosPhotos'), isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Bug: the Photos page opened from a running SOS can take photos (it used to say "No photos" with no button)', (t) async {
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(host(SosPhotosScreen(sosId: 's1', startedAt: DateTime(2026, 12, 31, 12, 50), active: true)));
    await t.pump();
    await t.pump();
    expect(find.text('No photos of this SOS on this phone.'), findsNothing);
    expect(find.byKey(const Key('sos-photos-again')), findsOneWidget);
    expect(find.byKey(const Key('sos-to-vault')), findsNothing); // saving would move them off the SOS
    expect(find.textContaining('Your guardians see only the photos you send'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Photos are never sent on their own: only the ones the user sends', (t) async {
    savePhoto('back_a.jpg');
    savePhoto('front_b.jpg');
    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(host(const Scaffold(body: SingleChildScrollView(child: SosPhotos(sosId: 's1', active: true)))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));

    expect(find.byKey(const Key('sos-photo-0-phone')), findsOneWidget);
    expect(find.byKey(const Key('sos-photo-1-phone')), findsOneWidget);
    expect(engineCalls.where((c) => c.method == 'sendSosPhotos'), isEmpty);
    expect(find.text('Send 2 photos to guardians'), findsOneWidget);

    // Send one from the full view.
    await t.tap(find.byKey(const Key('sos-photo-0')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.byKey(const Key('sos-photo-send-one')));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    final one = engineCalls.singleWhere((c) => c.method == 'sendSosPhotos');
    final sentPath = ((one.arguments as Map)['paths'] as List).single as String;
    expect(sentPath, endsWith('back_a.jpg'));

    // The engine marks it while uploading; then only the other one is offered.
    File('$sentPath.queued').writeAsStringSync('1');
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.byKey(const Key('sos-photo-0-sending')), findsOneWidget);
    expect(find.text('Send 1 photo to guardians'), findsOneWidget);

    await t.tap(find.byKey(const Key('sos-photos-send-all')));
    await t.pump();
    final all = engineCalls.where((c) => c.method == 'sendSosPhotos').last;
    expect(((all.arguments as Map)['paths'] as List).single, endsWith('front_b.jpg'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('After the SOS there is no Send button (the server takes photos only during the SOS)', (t) async {
    savePhoto('back_a.jpg');
    await t.pumpWidget(host(const Scaffold(body: SosPhotos(sosId: 's1', active: false))));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('sos-photo-0')), findsOneWidget);
    expect(find.byKey(const Key('sos-photos-send-all')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
