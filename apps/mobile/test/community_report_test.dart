import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/screens/community/community_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

/// A real (1 x 1) image, so the photo preview has its normal size.
const onePixel = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  testWidgets('Photo storage unreachable: says so, and the report can be sent without the photo', (t) async {
    final tmp = Directory.systemTemp.createTempSync('report');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final photo = File('${tmp.path}/p.jpg')..writeAsBytesSync(base64Decode(onePixel));
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/image_picker'),
      (c) async => photo.path,
    );

    final reports = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        if (req.url.host == 'storage') throw http.ClientException('Connection refused');
        http.Response j(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
        if (req.url.path == '/v1/community/photo-upload') {
          return j({'key': 'k', 'uploadUrl': 'http://storage/put', 'headers': <String, String>{}, 'expiresAt': '2026-12-17T00:00:00.000Z'});
        }
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        reports.add(body);
        return j({...body, 'photoUrl': null, 'official': false, 'status': 'pending', 'reason': null, 'createdAt': '2026-12-17T00:00:00.000Z'});
      }),
    )..token = 't';

    await t.binding.setSurfaceSize(const Size(420, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AppScope(
      state: AppState(api: api),
      child: MaterialApp(theme: buildTheme(), home: const CommunityReportScreen(areas: ['Sector 3'])),
    ));

    // File reads are real, so real time has to pass as well.
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await t.tap(find.text('Search area or use my location'));
    await settle();
    await t.tap(find.text('Sector 3'));
    await settle();
    await t.enterText(find.byKey(const Key('report-body')), 'poor lighting problem');
    await t.tap(find.byKey(const Key('add-photo')));
    await settle();

    await t.tap(find.text('Submit report'));
    await settle();
    expect(find.textContaining('The photo could not be uploaded'), findsOneWidget);
    expect(find.textContaining('No internet connection'), findsNothing);
    expect(reports, isEmpty);

    await t.tap(find.byTooltip('Remove photo'));
    await settle();
    await t.tap(find.text('Submit report'));
    await settle();
    expect(reports.single['body'], 'poor lighting problem');
    expect(reports.single.containsKey('photoKey'), isFalse);
  });
}
