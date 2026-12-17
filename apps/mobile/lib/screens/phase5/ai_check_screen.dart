import 'package:flutter/material.dart';

import '../../api/phase5_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// "Check a message or link": the person pastes text they chose to share. A set of written rules looks
/// for grooming, blackmail, money scams, self-harm and fake links, and says why. It is a signal, not proof.
class AiCheckScreen extends StatefulWidget {
  const AiCheckScreen({super.key, this.linkId});
  final String? linkId;
  @override
  State<AiCheckScreen> createState() => _AiCheckScreenState();
}

class _AiCheckScreenState extends State<AiCheckScreen> {
  late final AppState _state = AppScope.read(context);
  final _text = TextEditingController();
  Map<String, dynamic>? _result;
  bool _busy = false;
  bool _rated = false;

  Future<void> _check() async {
    setState(() { _busy = true; _result = null; _rated = false; });
    try {
      final r = await _state.api.aiAnalyze(_text.text.trim(), linkId: widget.linkId);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rate(String verdict) async {
    final alert = _result?['alertId'];
    if (alert == null) return;
    try {
      await _state.api.aiFeedback(_state.newId(), '$alert', verdict);
      if (mounted) setState(() => _rated = true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    if (r != null) return _resultView(r);
    return Scaffold(
      appBar: AppBar(title: const Text('Message check')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            const Text('Paste a message or link. We look for threats, pressure and scams.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
            const FormLabel('Message or link'),
            TextField(controller: _text, minLines: 4, maxLines: 8, maxLength: 5000, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'Paste it here', counterText: '')),
            const SizedBox(height: 14),
            const NoticeBox(
              text: 'Only messages you choose are checked. It is checked with written rules, not a person. A result is a warning sign, never proof.',
              icon: Icons.lock_outline,
              color: AppColors.green,
              background: AppColors.greenSoft,
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: FilledButton(onPressed: _busy || _text.text.trim().length < 3 ? null : _check, child: Text(_busy ? 'Checking…' : 'Check this message')),
        ),
      ]),
    );
  }

  Widget _resultView(Map<String, dynamic> r) {
    final band = '${r['band'] ?? ''}';
    final concern = band == 'critical' || band == 'high' || band == 'moderate';
    final signals = ((r['signals'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _result = null);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Result'), leading: BackButton(onPressed: () => setState(() => _result = null))),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
          concern
              ? const NoticeBox(text: 'Concerns found. This message has warning signs.', icon: Icons.warning_amber_rounded, color: AppColors.red, background: AppColors.redSoft)
              : const NoticeBox(text: 'No clear warning signs found. Stay careful.', icon: Icons.check, color: AppColors.green, background: AppColors.greenSoft),
          if (signals.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text('Why', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            MenuGroup(children: [
              for (final s in signals)
                MenuRow(icon: Icons.warning_amber_rounded, title: '${s['explanation']}', trailing: const SizedBox.shrink()),
            ]),
          ],
          if ('${r['guidance'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text('What to do', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 10),
            AppCard(child: Text('${r['guidance']}', style: const TextStyle(fontSize: 16.5, height: 1.45))),
          ],
          const SizedBox(height: 14),
          Text('${r['disclaimer'] ?? ''}', style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
          const SizedBox(height: 14),
          if (r['alertId'] != null && !_rated) ...[
            const Text('Was this right? Your answer helps improve the checks.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => _rate('correct'), child: const Text('Yes'))),
              const SizedBox(width: 12),
              Expanded(child: OutlinedButton(onPressed: () => _rate('false_positive'), child: const Text('Not a problem'))),
            ]),
          ],
          if (_rated) const Text('Thank you. This helps improve the checks.', style: TextStyle(color: AppColors.muted, fontSize: 16)),
        ]),
      ),
    );
  }
}
