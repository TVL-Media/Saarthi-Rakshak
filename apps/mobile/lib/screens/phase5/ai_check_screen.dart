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

  Color _color(String band) => switch (band) {
        'critical' => AppColors.red,
        'high' => AppColors.red,
        'moderate' => AppColors.amber,
        _ => AppColors.green,
      };

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final band = '${r?['band'] ?? ''}';
    final signals = ((r?['signals'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Check a message or link')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const NoticeBox(text: 'Paste a message or link you want checked. It is checked with written rules, not a person. A result is a warning sign, never proof.'),
        const SizedBox(height: 12),
        TextField(controller: _text, minLines: 4, maxLines: 8, maxLength: 5000, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Message or link', border: OutlineInputBorder())),
        const SizedBox(height: 8),
        FilledButton(onPressed: _busy || _text.text.trim().length < 3 ? null : _check, child: Text(_busy ? 'Checking…' : 'Check')),
        if (r != null) ...[
          const SizedBox(height: 16),
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                StatusPill(band.isEmpty ? '' : '${band[0].toUpperCase()}${band.substring(1)} concern', color: _color(band)),
                const SizedBox(width: 8),
                Text('Score ${r['riskScore']}/100', style: const TextStyle(color: AppColors.muted)),
              ]),
              const SizedBox(height: 8),
              Text('${r['guidance'] ?? ''}'),
              if (signals.isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('Why', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final s in signals) Text('• ${s['explanation']}'),
              ],
              const SizedBox(height: 8),
              Text('${r['disclaimer'] ?? ''}', style: const TextStyle(fontSize: 13, color: AppColors.muted)),
              if (r['alertId'] != null && !_rated) ...[
                const SizedBox(height: 10),
                Wrap(spacing: 8, children: [
                  OutlinedButton(onPressed: () => _rate('correct'), child: const Text('This was right')),
                  OutlinedButton(onPressed: () => _rate('false_positive'), child: const Text('False alarm')),
                ]),
              ],
              if (_rated) const Padding(padding: EdgeInsets.only(top: 8), child: Text('Thank you. This helps improve the checks.')),
            ]),
          ),
        ],
      ]),
    );
  }
}
