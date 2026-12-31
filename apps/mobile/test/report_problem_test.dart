import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/screens/settings/settings_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/theme.dart';

void main() {
  testWidgets('Bug 01: after sending a report the screen stays, shows it was sent, and leaves only on tap', (t) async {
    final tickets = <Map<String, dynamic>>[];
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        if (req.url.path == '/v1/support-tickets') tickets.add(body);
        return http.Response(jsonEncode({'id': 'tk1', ...body, 'status': 'open'}), 201, headers: {'content-type': 'application/json'});
      }),
    )..token = 't';

    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AppScope(
      state: AppState(api: api),
      child: MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const ReportProblemScreen())),
                child: const Text('Open report'),
              ),
            ),
          ),
        ),
      ),
    ));

    await t.tap(find.text('Open report'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('problem-guardian_sms')));
    await t.tap(find.byKey(const Key('device-details'))); // off: no phone details needed in the test
    await t.enterText(find.byType(TextField), 'My mother did not get the SMS.');
    await t.tap(find.text('Send'));
    await t.pumpAndSettle();

    expect(tickets.single['category'], 'guardian_sms');
    expect(tickets.single['message'], 'My mother did not get the SMS.');

    // Still on the report screen, now showing the confirmation and what was sent.
    expect(find.byKey(const Key('report-sent')), findsOneWidget);
    expect(find.text('Report sent'), findsOneWidget);
    expect(find.text('Received'), findsOneWidget);
    expect(find.text('Guardian SMS'), findsOneWidget);
    expect(find.text('My mother did not get the SMS.'), findsOneWidget);
    expect(find.text('Open report'), findsNothing);

    await t.tap(find.byKey(const Key('report-done')));
    await t.pumpAndSettle();
    expect(find.text('Open report'), findsOneWidget);
  });

  testWidgets('A failed send keeps the form and the text, with the error', (t) async {
    final api = ApiClient(
      baseUrl: 'http://server',
      client: MockClient((req) async => http.Response(jsonEncode({'message': 'Something went wrong'}), 500,
          headers: {'content-type': 'application/json'})),
    )..token = 't';

    await t.binding.setSurfaceSize(const Size(420, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(AppScope(
      state: AppState(api: api),
      child: MaterialApp(theme: buildTheme(), home: const ReportProblemScreen()),
    ));

    await t.tap(find.byKey(const Key('device-details')));
    await t.enterText(find.byType(TextField), 'The app stopped during a journey.');
    await t.tap(find.text('Send'));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('report-sent')), findsNothing);
    expect(find.text('The app stopped during a journey.'), findsOneWidget);
    expect(find.text('Send'), findsOneWidget);
  });
}
