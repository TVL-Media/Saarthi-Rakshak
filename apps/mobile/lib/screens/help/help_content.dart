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

// ---- Matching a question to an FAQ, whatever the word order, small typos or word forms ----------

/// Words that say nothing about the topic.
const _stop = {
  'i', 'me', 'my', 'mine', 'myself', 'the', 'a', 'an', 'to', 'do', 'does', 'did', 'done', 'is', 'am', 'are', 'was',
  'were', 'be', 'been', 'can', 'could', 'how', 'what', 'why', 'who', 'whom', 'which', 'when', 'where', 'if', 'of',
  'in', 'on', 'at', 'by', 'for', 'from', 'it', 'its', 'this', 'that', 'these', 'those', 'you', 'your', 'we', 'our',
  'us', 'and', 'or', 'but', 'so', 'should', 'would', 'will', 'shall', 'may', 'might', 'must', 'with', 'please', 'pls',
  'plz', 'tell', 'about', 'there', 'have', 'has', 'had', 'any', 'some', 'get', 'got', 'now', 'then', 'just', 'also',
  'want', 'know', 'way', 'use', 'using', 'one', 'someone', 'sir', 'mam', 'hai', 'hain', 'ka', 'ki',
  'ke', 'ko', 'se', 'mein', 'main', 'mera', 'meri', 'mere', 'kya', 'kaise', 'kyu', 'kyun', 'kab', 'kaun', 'aur', 'ye',
  'yeh', 'woh', 'kar', 'karo', 'karna', 'karu', 'karein', 'hota', 'hoga', 'ho', 'tha', 'what s', 'whats',
};

/// Other words for the same thing (also common Hinglish), turned into the word the FAQs use.
const _same = {
  'emergency': 'sos', 'panic': 'sos', 'alarm': 'sos',
  'guardians': 'guardian', 'gaurdian': 'guardian', 'gardian': 'guardian',
  'family': 'guardian', 'parents': 'guardian',
  'end': 'stop', 'finish': 'stop', 'band': 'stop', 'rok': 'stop', 'roko': 'stop', 'rokna': 'stop', 'switch': 'turn',
  'bhejo': 'send', 'bhejna': 'send', 'bhej': 'send', 'trigger': 'send', 'raise': 'send',
  'jodo': 'add', 'jodna': 'add', 'joden': 'add', 'jode': 'add', 'jod': 'add', 'jodu': 'add',
  'bheje': 'send', 'bhejein': 'send', 'bheju': 'send', 'hataye': 'remove', 'hatau': 'remove', 'mitaye': 'delete',
  'rokein': 'stop', 'roke': 'stop', 'hatao': 'remove', 'hatana': 'remove', 'hata': 'remove',
  'mitao': 'delete', 'mitana': 'delete', 'erase': 'delete', 'deactivate': 'delete',
  'net': 'internet', 'wifi': 'internet', 'offline': 'internet', 'signal': 'internet', 'network': 'internet',
  'safar': 'journey', 'yatra': 'journey', 'trip': 'journey', 'ride': 'journey', 'travel': 'journey', 'checkin': 'check',
  'shikayat': 'complaint', 'complain': 'complaint', 'grievance': 'complaint', 'issue': 'problem', 'bug': 'problem',
  'jagah': 'location', 'place': 'location', 'gps': 'location', 'tracking': 'track',
  'text': 'sms', 'msg': 'sms', 'message': 'sms', 'messages': 'sms',
  'invitation': 'invite', 'request': 'invite', 'accepted': 'accept',
  'nahi': 'not', 'nhi': 'not', 'na': 'not',
};

/// Same word in another form: "guardians" → "guardian", "deleted" → "delet", "stopping" → "stopp".
String _stem(String w) {
  if (w.length > 4 && w.endsWith('ies')) return '${w.substring(0, w.length - 3)}y';
  if (w.length > 5 && w.endsWith('ing')) return w.substring(0, w.length - 3);
  if (w.length > 4 && w.endsWith('ed')) return w.substring(0, w.length - 2);
  if (w.length > 4 && w.endsWith('es')) return w.substring(0, w.length - 2);
  if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
  return w;
}

/// The words that matter in a text, each in one form.
List<String> _terms(String text) => [
      for (final w in _clean(text).split(' '))
        if (w.isNotEmpty && !_stop.contains(w)) _stem(_same[w] ?? w),
    ];

/// Letters to change, add, remove or swap to turn [a] into [b] (stops early once over [max]).
int _distance(String a, String b, int max) {
  if ((a.length - b.length).abs() > max) return max + 1;
  final d = List.generate(a.length + 1, (i) => List.filled(b.length + 1, 0));
  for (var i = 0; i <= a.length; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= b.length; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= a.length; i++) {
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = [d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost].reduce((x, y) => x < y ? x : y);
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] && d[i - 2][j - 2] + 1 < v) {
        v = d[i - 2][j - 2] + 1;
      }
      d[i][j] = v;
    }
  }
  return d[a.length][b.length];
}

/// The same word, allowing a typo or two in longer words (short words must match exactly).
bool _alike(String a, String b) {
  if (a == b) return true;
  final shorter = a.length < b.length ? a.length : b.length;
  if (shorter < 4) return false;
  if (shorter >= 4 && (a.startsWith(b) || b.startsWith(a)) && (a.length - b.length).abs() <= 2) return true;
  return _distance(a, b, shorter >= 7 ? 2 : 1) <= (shorter >= 7 ? 2 : 1);
}

/// Each FAQ's words: from its question and its keywords.
final List<Set<String>> _faqTerms = [
  for (final f in faqs) {..._terms(f.question), for (final k in f.keywords) ..._terms(k)},
];

/// The words of each FAQ's question only (to prefer the FAQ whose question was asked).
final List<Set<String>> _questionTerms = [for (final f in faqs) _terms(f.question).toSet()];

/// How telling a word is: one found in few FAQs counts more than one found in many.
double _weight(String term) {
  final inFaqs = _faqTerms.where((t) => t.any((x) => _alike(x, term))).length;
  if (inFaqs == 0) return 0;
  return 1 + _ln(faqs.length / inFaqs);
}

double _ln(double x) {
  // Natural log without dart:math, close enough for weights.
  var n = 0;
  while (x > 2) {
    x /= 2.718281828;
    n++;
  }
  final y = (x - 1) / (x + 1);
  return n + 2 * (y + y * y * y / 3 + y * y * y * y * y / 5);
}

/// Which FAQ a question is about, or null when none fits.
int? matchFaq(String message) {
  final text = _clean(message);
  final words = text.split(' ');
  final asked = _terms(message).toSet();
  int? best;
  var bestScore = 0.0;
  for (var i = 0; i < faqs.length; i++) {
    var score = 0.0;
    for (final term in asked) {
      if (_faqTerms[i].any((x) => _alike(x, term))) score += _weight(term);
    }
    if (score == 0) continue;
    // Whole keyword phrases in the right order ("by mistake", "who can see") count extra.
    for (final k in faqs[i].keywords) {
      if (k.contains(' ') && _has(text, words, k)) score += 1.5;
    }
    // More of this FAQ's own question asked: a little extra, to settle near ties.
    final q = _questionTerms[i];
    if (q.isNotEmpty) score += q.where((x) => asked.any((t) => _alike(x, t))).length / q.length;
    if (score > bestScore) {
      best = i;
      bestScore = score;
    }
  }
  return bestScore >= 1.5 ? best : null;
}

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
  final faq = matchFaq(message);
  if (faq != null) return BotReply(faqs[faq].answer, faq: faq);
  if (text.isEmpty || _greetings.contains(text) || _greetings.contains(words.first)) {
    return const BotReply('Hello! Ask me about SOS, guardians, journeys, your location or your account.');
  }
  if (_thanks.any((k) => text.startsWith(k))) {
    return const BotReply('You are welcome. Stay safe!');
  }
  return const BotReply(
    'Sorry, I could not find an answer to that. You can send your question to our team; they reply within '
    '1 working day.',
    action: HelpAction.sendToTeam,
  );
}
