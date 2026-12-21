/// The 12 questions in Help & Support, and the help bot that answers from them. Everything here runs
/// on the phone: no question is sent anywhere unless the user taps "Send to our team".
class Faq {
  const Faq(this.question, this.answer, this.keywords);
  final String question;
  final String answer;

  /// Words (or the start of words) and phrases that point to this question.
  final List<String> keywords;
}

const faqs = <Faq>[
  Faq(
    'What does Sarthi Rakshak do?',
    'Sarthi Rakshak alerts your guardians and helps you call 112. When you press SOS, your guardians get your live '
        'location. On a journey, the app checks in with you if something looks wrong. It is not a 24/7 monitoring '
        'service, so in danger always call 112 as well.',
    ['what is this app', 'what does', 'about the app', 'monitor', '24/7', '24x7', 'who watches', 'control room'],
  ),
  Faq(
    'How do I send an SOS?',
    'Hold the red SOS button at the bottom of the screen for 1 second. A 5-second countdown starts, and you can '
        'cancel it without a PIN. After that, your guardians are alerted with your live location. You can also turn '
        'on shake or voice SOS in Settings → SOS Triggers.',
    ['sos', 'send', 'press', 'trigger', 'alert', 'shake', 'voice', 'widget', 'button', 'countdown'],
  ),
  Faq(
    'How do I stop an SOS?',
    'Open the SOS screen and tap "I\'m safe". Your guardians are told that you are safe, and their live-map link '
        'stops working 15 minutes later. If you pressed SOS by mistake, cancel it during the 5-second countdown and '
        'no one is alerted.',
    ['sos', 'stop', 'end', 'cancel', 'i m safe', 'im safe', 'turn off', 'false alarm', 'by mistake', 'mistake'],
  ),
  Faq(
    'Do my guardians need the app?',
    'No. Your guardians get an SMS with a link to see your live location in their browser. If a guardian also uses '
        'Sarthi Rakshak, they get the same alert as a notification in the app too.',
    ['guardian', 'need the app', 'need app', 'have the app', 'install', 'download', 'sms', 'text message', 'link'],
  ),
  Faq(
    'How do I add or change guardians?',
    'Open the Guardians tab and tap "Add Guardian". You can have up to 5 guardians. Each one gets an invite to '
        'accept. To edit or remove a guardian, tap the menu next to their name. Guardians cannot be removed during '
        'an SOS.',
    ['guardian', 'add', 'how many', 'limit', 'maximum', 'max', 'five', 'remove', 'change', 'edit', 'family', 'friend'],
  ),
  Faq(
    'My guardian has not accepted my invite. What now?',
    'In the Guardians tab, tap the menu next to their name and choose "Send invite again" or "Share invite link" '
        '(for example on WhatsApp). If they use the app, the request also waits for them in their app until they '
        'answer. SOS alerts reach them even before they accept, but journeys need at least one guardian who accepted.',
    ['accept', 'invite', 'invitation', 'pending', 'request', 'not answered', 'resend'],
  ),
  Faq(
    'What if I have no internet during an SOS?',
    'The app sends an SMS from your own SIM to each guardian with your location, and keeps trying to reach our '
        'server. Keep SMS permission on so this can work.',
    ['internet', 'offline', 'network', 'no data', 'signal', 'wifi', 'mobile data'],
  ),
  Faq(
    'How do journeys and check-ins work?',
    'Tap "Start journey" and choose where you are going. Your guardians can follow you live. The app checks in '
        'with you if you stop for 5 minutes, go 500 m off the route, or are 15 minutes late. Answer "I\'m fine", '
        '"Stuck in traffic" or "SOS". If you do not reply in 2 minutes, your guardians are alerted.',
    ['journey', 'trip', 'check-in', 'checkin', 'check in', 'route', 'late', 'stopped', 'travel', 'ride', 'cab'],
  ),
  Faq(
    'Who can see my location?',
    'Your guardians see your live location only during an SOS or a journey you start. Our support team sees it '
        'only while an SOS is active. Your location data is stored in India.',
    ['location', 'who can see', 'privacy', 'private', 'track', 'data', 'share', 'stored'],
  ),
  Faq(
    'Why should the app run in the background?',
    'An SOS, voice SOS and journey check-ins must work even when the app is closed. Open Safety Setup and allow '
        'location "all the time", notifications and SMS, and turn off battery saving for Sarthi Rakshak. Some '
        'phones (for example Xiaomi or Oppo) also need Autostart turned on.',
    ['battery', 'background', 'killed', 'stops working', 'not working', 'closed', 'notification', 'permission', 'autostart'],
  ),
  Faq(
    'How do I delete my account?',
    'Go to Settings → Delete My Account, type DELETE and confirm with an OTP. Your profile, guardians, places, '
        'journeys, location history and recordings are deleted. Past SOS alerts are kept without your name or '
        'number, for safety reports.',
    ['delete', 'remove my account', 'account', 'close account', 'erase', 'my data'],
  ),
  Faq(
    'How do I report a problem or raise a grievance?',
    'Go to Help & Support → Report a problem, or send your question to our team from this chat. Our team replies '
        'within 1 working day. Complaints are handled by our grievance officer.',
    ['complaint', 'complain', 'grievance', 'problem', 'issue', 'bug', 'report', 'contact', 'support', 'officer',
        'human', 'person', 'talk', 'team'],
  ),
];

/// What the help bot does under its reply.
enum HelpAction { none, sendToTeam, call112 }

class BotReply {
  const BotReply(this.text, {this.action = HelpAction.none, this.faq});
  final String text;
  final HelpAction action;

  /// Which question answered it (index into [faqs]).
  final int? faq;
}

const _danger = [
  'danger', 'unsafe', 'attack', 'following me', 'followed', 'kidnap', 'harass', 'scared', 'threat', 'hurt me',
  'help me', 'save me', 'bachao',
];
const _greetings = {'hi', 'hello', 'hey', 'namaste', 'hii', 'helo', 'good morning', 'good evening', 'good afternoon'};
const _thanks = ['thank', 'thanks', 'thx', 'ok thanks', 'dhanyavad', 'shukriya'];

String _clean(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9/ ]'), ' ').replaceAll(RegExp(r' +'), ' ').trim();

bool _has(String text, List<String> words, String key) =>
    key.contains(' ') ? ' $text '.contains(' $key') : words.any((w) => w.startsWith(key));

/// The bot's answer to one message. Danger always comes first: this chat can never send help.
BotReply botReply(String message) {
  final text = _clean(message);
  final words = text.split(' ');
  if (_danger.any((k) => _has(text, words, k))) {
    return const BotReply(
      'If you are in danger, hold the red SOS button for 1 second to alert your guardians, or call 112 now. '
      'This chat cannot send help.',
      action: HelpAction.call112,
    );
  }
  if (text.isEmpty || _greetings.contains(text)) {
    return const BotReply('Hello! Ask me about SOS, guardians, journeys, your location or your account.');
  }
  if (_thanks.any((k) => text.startsWith(k))) {
    return const BotReply('You are welcome. Stay safe!');
  }
  var best = -1;
  var bestScore = 0;
  for (var i = 0; i < faqs.length; i++) {
    // Longer matches count more, so "internet" outweighs the "sos" that many questions share.
    final score = faqs[i].keywords.where((k) => _has(text, words, k)).fold(0, (sum, k) => sum + k.length);
    if (score > bestScore) {
      best = i;
      bestScore = score;
    }
  }
  if (best < 0) {
    return const BotReply(
      'Sorry, I could not find an answer to that. You can send your question to our team; they reply within '
      '1 working day.',
      action: HelpAction.sendToTeam,
    );
  }
  return BotReply(faqs[best].answer, faq: best);
}
