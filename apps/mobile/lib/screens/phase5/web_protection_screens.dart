import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api/phase5_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../phase4/phase4_common.dart';

/// Parent: websites blocked or always allowed for this child, and the blocked attempts.
/// Only blocked attempts are kept. Browsing history is never collected. Android only.
class WebProtectionScreen extends StatefulWidget {
  const WebProtectionScreen({super.key, required this.linkId});
  final String linkId;
  @override
  State<WebProtectionScreen> createState() => _WebProtectionScreenState();
}

class _WebProtectionScreenState extends State<WebProtectionScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();

  Future<void> _add() async {
    final domain = TextEditingController();
    var action = 'block';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Add a website'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: domain, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Website, e.g. example.com')),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [ButtonSegment(value: 'block', label: Text('Block')), ButtonSegment(value: 'allow', label: Text('Always allow'))],
              selected: {action},
              onSelectionChanged: (s) => set(() => action = s.first),
            ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true) return;
    await _do(() => _state.api.addWebRule(widget.linkId, domain.text.trim(), action));
  }

  Future<void> _do(Future<void> Function() f) async {
    try {
      await f();
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Website protection')),
        floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('Add website')),
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.webProtection(widget.linkId),
          builder: (c, d, reload) {
            List<Map<String, dynamic>> list(Object? v) => ((v as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
            final rules = list(d['rules']);
            final alerts = list(d['alerts']);
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 90), children: [
                NoticeBox(text: '${d['notice'] ?? 'Websites known to be harmful are blocked for everyone. You can add your own.'}'),
                const SizedBox(height: 12),
                const SectionLabel('Your list'),
                if (rules.isEmpty) const Text('No websites added yet.', style: TextStyle(color: AppColors.muted)),
                for (final r in rules)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(r['action'] == 'block' ? Icons.block : Icons.check_circle_outline, color: r['action'] == 'block' ? AppColors.red : AppColors.green),
                    title: Text('${r['domain']}'),
                    subtitle: Text(r['action'] == 'block' ? 'Blocked' : 'Always allowed'),
                    trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _do(() => _state.api.deleteWebRule(widget.linkId, '${r['id']}'))),
                  ),
                const SizedBox(height: 12),
                const SectionLabel('Blocked attempts'),
                if (alerts.isEmpty) const Text('Nothing was blocked recently.', style: TextStyle(color: AppColors.muted)),
                for (final a in alerts)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('${a['domain']}'),
                    subtitle: Text(DateFormat('d MMM, h:mm a').format(DateTime.parse('${a['at']}').toLocal())),
                  ),
              ]),
            );
          },
        ),
      );
}
