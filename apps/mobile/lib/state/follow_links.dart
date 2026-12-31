import 'app_state.dart';

/// Someone who has this user as a guardian, with a live map that is still open.
class LiveFollow {
  LiveFollow({required this.who, required this.url, required this.text, required this.at, required this.sos});

  final String who;
  final String url;

  /// The message it came in (shown under the name).
  final String text;
  final DateTime at;

  /// An SOS (red), not a journey.
  final bool sos;
}

final _link = RegExp(r'https?://[^\s]+/l/[^\s]+');

/// Messages that open (or renew) a live map, with the person's name. Same texts as the SMS
/// (server: journeys.service, sos.service, safety-timers.service).
final _starts = <(RegExp, bool)>[
  (RegExp(r'^(.+?) started a journey to '), false),
  (RegExp(r"^We lost contact with (.+?)'s phone"), false),
  (RegExp(r'^(?:TEST: )?SOS from (.+?) on Sarthi Rakshak'), true),
  (RegExp(r"^(?:TEST: )?(.+?)'s SOS live location"), true),
  (RegExp(r"^REMINDER: (.+?)'s SOS"), true),
];

/// Messages that end it.
final _ends = [
  RegExp(r'^(.+?) reached .* safely\.'),
  RegExp(r'^(.+?) ended the journey to '),
  RegExp(r'^(?:TEST: )?(.+?) is safe and has ended the SOS'),
];

/// Live maps this guardian can go back to: the newest link per person from guardian alerts,
/// until that person's journey or SOS ends, and for at most [keep] (the page itself says when a
/// link has closed). Lets a guardian who closed the browser or the app open it again.
List<LiveFollow> liveFollows(List<AppNotice> notices, DateTime now, {Duration keep = const Duration(hours: 12)}) {
  final open = <String, LiveFollow>{};
  final oldestFirst = [...notices]..sort((a, b) => a.at.compareTo(b.at));
  for (final n in oldestFirst) {
    if (n.type != 'guardian_alert') continue;
    final body = (n.body ?? '').trim();
    final ended = _ends.map((r) => r.firstMatch(body)).whereType<RegExpMatch>().firstOrNull;
    if (ended != null) {
      open.remove(ended.group(1)!.trim());
      continue;
    }
    final url = _link.firstMatch(body)?.group(0)?.replaceAll(RegExp(r'[.,;)]+$'), '');
    if (url == null) continue;
    for (final (r, sos) in _starts) {
      final m = r.firstMatch(body);
      if (m == null) continue;
      final who = m.group(1)!.trim();
      // A journey alert never turns an open SOS back into a journey.
      final wasSos = open[who]?.sos ?? false;
      open[who] = LiveFollow(who: who, url: url, text: body, at: n.at, sos: sos || (wasSos && !body.contains('started a journey')));
      break;
    }
  }
  return open.values.where((f) => now.difference(f.at) < keep).toList()..sort((a, b) => b.at.compareTo(a.at));
}
