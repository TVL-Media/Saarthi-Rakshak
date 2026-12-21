import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../screens/help/help_content.dart';

class HelpMessage {
  const HelpMessage({required this.fromUser, required this.text, required this.at, this.action = HelpAction.none, this.sent = false});
  final bool fromUser;
  final String text;
  final DateTime at;
  final HelpAction action;

  /// "Send to our team" was used: the question went to the team as a problem report.
  final bool sent;

  HelpMessage markSent() => HelpMessage(fromUser: fromUser, text: text, at: at, action: action, sent: true);

  Map<String, dynamic> toJson() =>
      {'u': fromUser, 't': text, 'at': at.millisecondsSinceEpoch, 'a': action.name, if (sent) 's': true};

  factory HelpMessage.fromJson(Map<String, dynamic> j) => HelpMessage(
        fromUser: j['u'] == true,
        text: '${j['t'] ?? ''}',
        at: DateTime.fromMillisecondsSinceEpoch((j['at'] as num).toInt()),
        action: HelpAction.values.firstWhere((a) => a.name == j['a'], orElse: () => HelpAction.none),
        sent: j['s'] == true,
      );
}

class HelpChat {
  const HelpChat({required this.startedAt, required this.messages});
  final DateTime startedAt;
  final List<HelpMessage> messages;

  Map<String, dynamic> toJson() =>
      {'startedAt': startedAt.millisecondsSinceEpoch, 'messages': messages.map((m) => m.toJson()).toList()};

  factory HelpChat.fromJson(Map<String, dynamic> j) => HelpChat(
        startedAt: DateTime.fromMillisecondsSinceEpoch((j['startedAt'] as num).toInt()),
        messages: ((j['messages'] as List?) ?? const []).map((m) => HelpMessage.fromJson((m as Map).cast())).toList(),
      );
}

/// The help chat, kept on this phone only (per account). A chat stays open for 24 hours from its
/// first message; after that it moves to "Past chats" (read-only) and a new one starts.
class HelpChatStore {
  HelpChatStore(this.userId, {DateTime Function()? now}) : _now = now ?? DateTime.now;
  final String userId;
  final DateTime Function() _now;

  static const keepOpen = Duration(hours: 24);

  /// Past chats kept on the phone (the oldest go first).
  static const maxPast = 30;

  String get _currentKey => 'help_chat_$userId';
  String get _pastKey => 'help_chats_past_$userId';

  /// The open chat, or null when there is none (one older than 24 hours is moved to Past chats).
  Future<HelpChat?> current() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_currentKey);
    if (raw == null) return null;
    HelpChat chat;
    try {
      chat = HelpChat.fromJson((jsonDecode(raw) as Map).cast());
    } catch (_) {
      await prefs.remove(_currentKey);
      return null;
    }
    if (_now().difference(chat.startedAt) < keepOpen) return chat;
    final past = [chat, ...await this.past()].take(maxPast).toList();
    await prefs.setString(_pastKey, jsonEncode(past.map((c) => c.toJson()).toList()));
    await prefs.remove(_currentKey);
    return null;
  }

  Future<void> save(HelpChat chat) async =>
      (await SharedPreferences.getInstance()).setString(_currentKey, jsonEncode(chat.toJson()));

  /// Closed chats, newest first.
  Future<List<HelpChat>> past() async {
    final raw = (await SharedPreferences.getInstance()).getString(_pastKey);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List).map((c) => HelpChat.fromJson((c as Map).cast())).toList();
    } catch (_) {
      return [];
    }
  }
}
