import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sarthi_rakshak/api/api_client.dart';
import 'package:sarthi_rakshak/api/models.dart';
import 'package:sarthi_rakshak/screens/help/help_content.dart';
import 'package:sarthi_rakshak/screens/help/help_screen.dart';
import 'package:sarthi_rakshak/state/app_state.dart';
import 'package:sarthi_rakshak/state/help_chat.dart';
import 'package:sarthi_rakshak/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client_test.dart' as fixtures;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Help bot', () {
    int? faqOf(String q) => botReply(q).faq;
    String question(String q) => faqs[faqOf(q)!].question;

    test('there are 12 questions, each with an answer', () {
      expect(faqs, hasLength(12));
      for (final f in faqs) {
        expect(f.answer.length, greaterThan(40));
      }
    });

    test('answers common questions from the right FAQ', () {
      expect(question('How do I send SOS?'), 'How do I send an SOS?');
      expect(question('how to stop sos'), 'How do I stop an SOS?');
      expect(question('I pressed SOS by mistake'), 'How do I stop an SOS?');
      expect(question('my guardian did not get the sms'), 'Do my guardians need the app?');
      expect(question('Guardian has not accepted my invite'), 'My guardian has not accepted my invite. What now?');
      expect(question('how many guardians can I add'), 'How do I add or change guardians?');
      expect(question('what if there is no internet'), 'What if I have no internet during an SOS?');
      expect(question('why am I getting check-in on journey'), 'How do journeys and check-ins work?');
      expect(question('who can see my location'), 'Who can see my location?');
      expect(question('app stops working in background'), 'Why should the app run in the background?');
      expect(question('delete my data'), 'How do I delete my account?');
      expect(question('I want to file a complaint'), 'How do I report a problem or raise a grievance?');
      for (final f in faqs) {
        expect(botReply(f.question).faq, faqs.indexOf(f), reason: f.question);
      }
    });

    test('danger always points to SOS and 112, never to an FAQ', () {
      for (final q in ['someone is following me', 'I am in danger', 'help me please', 'bachao']) {
        final r = botReply(q);
        expect(r.action, HelpAction.call112, reason: q);
        expect(r.text, contains('112'));
      }
    });

    test('greets, thanks, and offers the team when it does not know', () {
      expect(botReply('Hello').text, startsWith('Hello!'));
      expect(botReply('thank you').text, contains('welcome'));
      expect(botReply('what is the weather in paris').action, HelpAction.sendToTeam);
    });
  });

  group('24 hours', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('the chat stays for 24 hours from its start, then moves to Past chats', () async {
      final start = DateTime(2026, 12, 21, 10);
      var now = start;
      final store = HelpChatStore('u1', now: () => now);
      await store.save(HelpChat(startedAt: start, messages: [HelpMessage(fromUser: true, text: 'hi', at: start)]));

      now = start.add(const Duration(hours: 23, minutes: 59));
      expect((await store.current())!.messages.single.text, 'hi');
      expect(await store.past(), isEmpty);

      now = start.add(const Duration(hours: 24));
      expect(await store.current(), isNull);
      final past = await store.past();
      expect(past.single.messages.single.text, 'hi');
      expect(await HelpChatStore('u2').past(), isEmpty); // another account on this phone sees nothing
    });
  });

  group('Chat screen', () {
    late List<Map<String, dynamic>> tickets;

    setUp(() {
      tickets = [];
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('sarthi/engine'),
        (c) async => c.method == 'deviceInfo' ? {'appVersion': '1.1.21', 'model': 'Pixel'} : null,
      );
    });

    AppState makeState() => AppState(
          api: ApiClient(
            baseUrl: 'http://server',
            client: MockClient((req) async {
              if (req.url.path == '/v1/support-tickets') tickets.add(jsonDecode(req.body) as Map<String, dynamic>);
              return http.Response('', 204);
            }),
          )..token = 't',
        )..me = Me.fromJson(fixtures.me);

    Future<void> open(WidgetTester t, AppState s, DateTime Function() now) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: buildTheme(), home: HelpChatScreen(now: now))));
      await t.pumpAndSettle();
    }

    Future<void> ask(WidgetTester t, String q) async {
      await t.enterText(find.byKey(const Key('help-input')), q);
      await t.tap(find.byKey(const Key('help-send')));
      await t.pumpAndSettle();
    }

    testWidgets('answers, keeps the chat when opened again within 24 hours, and starts fresh after', (t) async {
      final start = DateTime(2026, 12, 21, 10);
      var now = start;
      final state = makeState();
      await open(t, state, () => now);
      await ask(t, 'how to stop sos');
      expect(find.text(faqs[2].answer), findsOneWidget);

      now = start.add(const Duration(hours: 20));
      await t.pumpWidget(const SizedBox());
      await open(t, state, () => now);
      expect(find.text('how to stop sos'), findsOneWidget);

      now = start.add(const Duration(hours: 25));
      await t.pumpWidget(const SizedBox());
      await open(t, state, () => now);
      expect(find.text('how to stop sos'), findsNothing);

      await t.tap(find.byTooltip('Past chats'));
      await t.pumpAndSettle();
      expect(find.text('how to stop sos'), findsOneWidget);
    });

    testWidgets('a question the bot cannot answer can be sent to the team once', (t) async {
      await open(t, makeState(), DateTime.now);
      await ask(t, 'what is the weather in paris today');
      await t.tap(find.text('Send to our team'));
      await t.pumpAndSettle();
      expect(tickets, hasLength(1));
      expect(tickets.single['category'], 'other');
      expect(tickets.single['message'], 'From the help chat: what is the weather in paris today');
      expect(find.text('Send to our team'), findsNothing);
      expect(find.text('Sent to our team'), findsOneWidget);
    });
  });

  testWidgets('Help & Support shows the 12 questions and opens an answer', (t) async {
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(AppScope(
      state: AppState(api: ApiClient(baseUrl: 'http://server')),
      child: MaterialApp(theme: buildTheme(), home: const HelpScreen()),
    ));
    expect(find.byKey(const Key('faq-0')), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNWidgets(12));
    await t.ensureVisible(find.text(faqs[11].question));
    await t.pumpAndSettle();
    await t.tap(find.text(faqs[11].question));
    await t.pumpAndSettle();
    expect(find.text(faqs[11].answer), findsOneWidget);
  });
}
