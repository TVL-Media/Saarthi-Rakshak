import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/api_client.dart';
import '../../state/app_state.dart';
import '../../state/help_chat.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../settings/settings_screen.dart' show ReportProblemScreen;
import 'help_content.dart';

/// Help & Support: the help chat, the 12 questions, past chats and "Report a problem".
class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    return Scaffold(
      appBar: AppBar(title: const Text('Help & Support')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
        const NoticeBox(
          icon: Icons.sos,
          color: AppColors.red,
          background: AppColors.redSoft,
          text: 'In danger? Hold the red SOS button or call 112. Sarthi Rakshak alerts your guardians and helps you '
              'call 112. It is not a 24/7 monitoring service.',
        ),
        const SizedBox(height: 16),
        MenuGroup(children: [
          MenuRow(
            key: const Key('help-chat'),
            icon: Icons.chat_bubble_outline,
            accent: true,
            title: 'Chat with us',
            subtitle: 'Instant answers. Your chat stays here for 24 hours.',
            onTap: () => open(const HelpChatScreen()),
          ),
          MenuRow(icon: Icons.history, title: 'Past chats', onTap: () => open(const PastChatsScreen())),
          MenuRow(icon: Icons.report_problem_outlined, title: 'Report a problem', onTap: () => open(const ReportProblemScreen())),
        ]),
        const SectionLabel('Frequently asked questions'),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            for (final (i, f) in faqs.indexed) ...[
              if (i > 0) const Divider(height: 1, thickness: 1, color: Color(0xFFF0ECE7)),
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  key: Key('faq-$i'),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  expandedAlignment: Alignment.topLeft,
                  iconColor: AppColors.red,
                  title: Text(f.question, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                  children: [Text(f.answer, style: const TextStyle(color: Color(0xFF4B5563), height: 1.45, fontSize: 14.5))],
                ),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// The help chat: the bot answers from the questions above. Kept on this phone for 24 hours from
/// the first message, then it moves to Past chats.
class HelpChatScreen extends StatefulWidget {
  const HelpChatScreen({super.key, this.now});

  /// The clock (tests only).
  final DateTime Function()? now;

  @override
  State<HelpChatScreen> createState() => _HelpChatScreenState();
}

class _HelpChatScreenState extends State<HelpChatScreen> {
  late final AppState _state = AppScope.read(context);
  late final HelpChatStore _store = HelpChatStore(_state.me?.id ?? 'none', now: widget.now);
  DateTime _now() => (widget.now ?? DateTime.now)();
  final _input = TextEditingController();
  final _scroll = ScrollController();
  HelpChat? _chat;
  bool _loaded = false;
  int? _sending;

  @override
  void initState() {
    super.initState();
    _store.current().then((c) {
      if (!mounted) return;
      setState(() {
        _chat = c;
        _loaded = true;
      });
      _toEnd();
    });
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Back to the newest message (the list is reversed: the bottom is offset 0).
  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });

  Future<void> _save(List<HelpMessage> messages) async {
    final chat = HelpChat(startedAt: _chat?.startedAt ?? _now(), messages: messages);
    setState(() => _chat = chat);
    _toEnd();
    await _store.save(chat);
  }

  Future<void> _ask(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) return;
    _input.clear();
    final reply = botReply(text);
    final at = _now();
    await _save([
      ...?_chat?.messages,
      HelpMessage(fromUser: true, text: text, at: at),
      HelpMessage(fromUser: false, text: reply.text, at: at, action: reply.action),
    ]);
  }

  /// "Send to our team": the question before this answer goes in as a problem report.
  Future<void> _sendToTeam(int index) async {
    final messages = _chat!.messages;
    final question = index > 0 && messages[index - 1].fromUser ? messages[index - 1].text : '';
    setState(() => _sending = index);
    try {
      final info = await _state.engine.deviceInfo();
      await _state.api.reportProblem('other', 'From the help chat: $question',
          appVersion: info['appVersion'] as String?, deviceModel: info['model'] as String?);
      final at = _now();
      await _save([
        for (final (i, m) in messages.indexed) i == index ? m.markSent() : m,
        HelpMessage(fromUser: false, text: 'Sent. Our team will reply within 1 working day.', at: at),
      ]);
    } on ApiException catch (e) {
      if (mounted) showError(context, e);
    } catch (_) {
      if (mounted) showInfo(context, 'Could not send. Check your internet and try again.');
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final messages = _chat?.messages ?? const <HelpMessage>[];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Help chat'),
        actions: [
          IconButton(
            tooltip: 'Past chats',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PastChatsScreen())),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: !_loaded
              ? const Center(child: CircularProgressIndicator())
              // Anchored at the bottom like any chat, so the newest answer is always on screen (a
              // list scrolled "to the end" could stop short of it, as long answers are measured late).
              // Short chats still start at the top.
              : Align(
                  alignment: Alignment.topCenter,
                  child: ListView(
                    controller: _scroll,
                    reverse: true,
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Answers come from our help guide. This chat stays here for 24 hours, then moves to Past chats.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted, fontSize: 13),
                    ),
                  ),
                  _Bubble(
                    message: HelpMessage(
                      fromUser: false,
                      text: 'Hi! I am the Sarthi Rakshak help assistant. Ask a question or pick one below.',
                      at: _chat?.startedAt ?? _now(),
                    ),
                  ),
                  if (messages.isEmpty)
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final f in faqs.take(6))
                        ActionChip(
                          label: Text(f.question),
                          backgroundColor: Colors.white,
                          side: const BorderSide(color: AppColors.line),
                          onPressed: () => _ask(f.question),
                        ),
                    ]),
                  for (final (i, m) in messages.indexed)
                    _Bubble(
                      message: m,
                      busy: _sending == i,
                      onSend: m.action == HelpAction.sendToTeam && !m.sent ? () => _sendToTeam(i) : null,
                    ),
                    ].reversed.toList(),
                  ),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 10),
            child: Row(children: [
              Expanded(
                child: TextField(
                  key: const Key('help-input'),
                  controller: _input,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: _ask,
                  decoration: const InputDecoration(hintText: 'Type your question', counterText: ''),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                key: const Key('help-send'),
                tooltip: 'Send',
                style: IconButton.styleFrom(backgroundColor: AppColors.red),
                onPressed: () => _ask(_input.text),
                icon: const Icon(Icons.send, color: Colors.white),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, this.onSend, this.busy = false});
  final HelpMessage message;
  final VoidCallback? onSend;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final m = message;
    final mine = m.fromUser;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          decoration: BoxDecoration(
            color: mine ? AppColors.red : Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
            border: mine ? null : Border.all(color: AppColors.line),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.text, style: TextStyle(color: mine ? Colors.white : AppColors.ink, height: 1.4, fontSize: 15)),
            if (m.action == HelpAction.call112)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: FilledButton.icon(
                  onPressed: () => launchUrl(Uri.parse('tel:112')),
                  icon: const Icon(Icons.call),
                  label: const Text('Call 112'),
                ),
              ),
            if (m.action == HelpAction.sendToTeam)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: m.sent
                    ? const Text('Sent to our team', style: TextStyle(color: AppColors.green, fontWeight: FontWeight.w600))
                    : OutlinedButton(
                        onPressed: busy ? null : onSend,
                        child: busy
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Send to our team'),
                      ),
              ),
            const SizedBox(height: 4),
            Text(DateFormat('h:mm a').format(m.at),
                style: TextStyle(fontSize: 11.5, color: mine ? const Color(0xD9FFFFFF) : AppColors.muted)),
          ]),
        ),
      ),
    );
  }
}

/// Chats older than 24 hours, read-only, newest first.
class PastChatsScreen extends StatelessWidget {
  const PastChatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = HelpChatStore(AppScope.read(context).me?.id ?? 'none');
    return Scaffold(
      appBar: AppBar(title: const Text('Past chats')),
      body: FutureBuilder<List<HelpChat>>(
        // Moves a chat that just turned 24 hours old here first.
        future: store.current().then((_) => store.past()),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final chats = snap.data!;
          if (chats.isEmpty) {
            return const Center(
              child: EmptyState(icon: Icons.history, text: 'No past chats.\nA chat moves here 24 hours after it started.'),
            );
          }
          return ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 24), children: [
            MenuGroup(children: [
              for (final c in chats)
                MenuRow(
                  icon: Icons.chat_bubble_outline,
                  title: DateFormat('d MMM yyyy, h:mm a').format(c.startedAt),
                  subtitle: c.messages.firstWhere((m) => m.fromUser, orElse: () => c.messages.first).text,
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => _PastChatScreen(c))),
                ),
            ]),
          ]);
        },
      ),
    );
  }
}

class _PastChatScreen extends StatelessWidget {
  const _PastChatScreen(this.chat);
  final HelpChat chat;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(DateFormat('d MMM yyyy').format(chat.startedAt))),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('This chat has closed. Start a new one from Help & Support.',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ),
          for (final m in chat.messages) _Bubble(message: m),
        ]),
      );
}
