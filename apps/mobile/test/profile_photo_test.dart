import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/auth/profile_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;
import 'community_report_test.dart' show onePixel;

/// The profile photo can be taken with the camera or chosen from the gallery.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (label, source) in [('Take a photo', 0), ('Choose from gallery', 1)]) {
    testWidgets('Profile photo: "$label"', (t) async {
      SharedPreferences.setMockInitialValues({});
      final tmp = Directory.systemTemp.createTempSync('profile');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final photo = File('${tmp.path}/p.png')..writeAsBytesSync(base64Decode(onePixel));
      final picks = <Map>[];
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/image_picker'), (c) async {
        picks.add(c.arguments as Map);
        return photo.path;
      });
      final state = AppState(
        api: ApiClient(baseUrl: 'http://server', client: MockClient((_) async => throw http.ClientException('offline')))..token = 't',
      )..me = Me.fromJson(fixtures.me);
      await t.pumpWidget(AppScope(state: state, child: MaterialApp(theme: buildTheme(), home: const ProfileScreen(fromSettings: true))));

      await t.tap(find.byKey(const Key('profile-photo')));
      await t.pumpAndSettle();
      expect(picks, isEmpty); // asks first
      await t.tap(find.text(label));
      for (var i = 0; i < 10; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump(const Duration(milliseconds: 100));
      }

      expect(picks.single['source'], source); // 0 = camera, 1 = gallery
      expect(state.localPhoto, base64Decode(onePixel));
    });
  }
}
