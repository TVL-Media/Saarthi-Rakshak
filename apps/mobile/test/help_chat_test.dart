import 'dart:convert';
import 'dart:math';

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

    test('every question is answered with its words in any order, in lower case, or with a typo', () {
      final random = Random(7);
      for (final (i, f) in faqs.indexed) {
        final words = f.question.replaceAll(RegExp(r'[?.]'), '').split(' ');
        final longest = words.reduce((a, b) => a.length >= b.length ? a : b);
        final tries = <String>[
          words.reversed.join(' '),
          f.question.toLowerCase(),
          for (var n = 0; n < 5; n++) ([...words]..shuffle(random)).join(' '),
          // Two letters swapped in the longest word ("guardians" → "guadrians").
          words
              .map((w) => w == longest && w.length > 5 ? w.substring(0, 3) + w[4] + w[3] + w.substring(5) : w)
              .join(' '),
        ];
        for (final q in tries) {
          expect(matchFaq(q), i, reason: '"$q" should be: ${f.question}');
        }
      }
    });

    test('everyday wording, typos and Hinglish', () {
      const asked = {
        'sos kaise bheje': 1,
        'how to trigger emergency alert': 1,
        'sos band kaise kare': 2,
        'cancel the sos i pressed by mistake': 2,
        'gaurdian ko app chahiye kya': 3,
        'does my family need to install the app': 3,
        'guardian kaise jode': 4,
        'can i add more than 5 guardians': 4,
        'invite not accepted yet': 5,
        'guardian ne request accept nahi ki': 5,
        'sos without intrnet': 6,
        'no network during emergency': 6,
        'what happens if i stop during my journey': 7,
        'safar mein check in kyu aata hai': 7,
        'can anyone track me': 8,
        'who sees my location': 8,
        'app gets killed in backround': 9,
        'battery saver stopping app': 9,
        'delet my acount': 10,
        'account kaise delete kare': 10,
        'shikayat kaise kare': 11,
        'i want to raise a complaint': 11,
        'what does sarthi rakshak do': 0,
        'is it a 24x7 monitoring service': 0,
        'stop sos how': 2,
        'guardian accept not invite': 5,
        'my location who can see': 8,
        'how to change guardian name': 4,
        'my guardian did not get the sms': 3,
        'who can see where i am': 8,
      };
      for (final e in asked.entries) {
        expect(matchFaq(e.key), e.value, reason: '"${e.key}" should be: ${faqs[e.value].question}');
      }
    });

    test('QA: "what can you answer" lists the topics instead of a random FAQ', () {
      for (final q in ['tum kya kya answer de sakte ho', 'aap kya kya bata sakte ho', 'what can you answer?', 'What can I ask?']) {
        final r = botReply(q);
        expect(r.faq, isNull, reason: q);
        expect(r.text, startsWith('I can answer questions about'), reason: q);
      }
      expect(botReply('sos kya kya karta hai').faq, 1); // a topic was asked: that answer
    });

    test('QA: "invitation send hogya?" gets the invite answer, which says how to check it', () {
      final r = botReply('invitation send hogya?');
      expect(r.faq, 5);
      expect(r.text, contains('"Invited" until they accept'));
      expect(matchFaq('my guardian has not answered'), 5);
      expect(matchFaq('invite chala gaya kya'), 5);
    });

    test('QA: questions that used to get a wrong answer', () {
      String? asked(String q) {
        final i = botReply(q).faq;
        return i == null ? null : allAnswers[i].question;
      }

      const expected = {
        'otp nahi aa raha': 'I cannot log in or the code does not come.',
        'login nahi ho raha': 'I cannot log in or the code does not come.',
        'can my guardian hear the audio': 'Who can listen to my SOS recordings?',
        'recording kaun sun sakta hai': 'Who can listen to my SOS recordings?',
        'police ko message jata hai kya': 'Does the app alert the police?',
        'why is the app asking for camera': 'Why does the app use the camera?',
        'fake call kaise kare': 'How does Fake call work?',
        'what is mere saboot': 'What is Mere Saboot?',
        'is my data safe': 'Who can see my location?',
        'app band ho jata hai': 'Why should the app run in the background?',
        'how does voice sos work': 'How do I send an SOS?',
      };
      for (final e in expected.entries) {
        expect(asked(e.key), e.value, reason: e.key);
      }
      expect(botReply('app free hai kya').action, HelpAction.sendToTeam); // not known: our team, not a random FAQ
      expect(botReply('thank you').text, contains('welcome'));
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

    testWidgets('after an unknown question, every next question and its answer show on screen', (t) async {
      await open(t, makeState(), DateTime.now);
      final input = t.getRect(find.byKey(const Key('help-input')));
      for (final (q, answer) in [
        ('what is the weather in paris today', null),
        ('how to stop sos', faqs[2].answer),
        ('another strange question xyz', null),
        ('who can see my location', faqs[8].answer),
        ('why should the app run in background', faqs[9].answer),
        ('how do journeys and check ins work', faqs[7].answer),
        ('delete my account', faqs[10].answer),
      ]) {
        await ask(t, q);
        // The question just sent is above the typing box, not hidden below it.
        final asked = t.getRect(find.text(q).last);
        expect(asked.bottom, lessThanOrEqualTo(input.top), reason: q);
        expect(asked.top, greaterThan(0), reason: q);
        if (answer != null) {
          final shown = t.getRect(find.text(answer).last);
          expect(shown.bottom, lessThanOrEqualTo(input.top), reason: 'answer to $q');
        } else {
          expect(t.getRect(find.text('Send to our team').last).bottom, lessThanOrEqualTo(input.top), reason: q);
        }
      }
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
