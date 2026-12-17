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

  final _domain = TextEditingController();

  @override
  void dispose() {
    _domain.dispose();
    super.dispose();
  }

  Future<void> _add(String action) async {
    final d = _domain.text.trim();
    if (d.length < 3) return showInfo(context, 'Enter a website, for example example.com');
    await _do(() => _state.api.addWebRule(widget.linkId, d, action));
    _domain.clear();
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
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.webProtection(widget.linkId),
          builder: (c, d, reload) {
            List<Map<String, dynamic>> list(Object? v) => ((v as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
            final rules = list(d['rules']);
            final alerts = list(d['alerts']);
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
                const AppCard(
                  padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
                  child: Row(children: [
                    IconTile(Icons.language, size: 46),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Website protection', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        Text('Only website names are checked', style: TextStyle(fontSize: 14.5, color: AppColors.muted)),
                      ]),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
                NoticeBox(
                  text: '${d['notice'] ?? 'Known harmful websites are blocked for everyone. You can add your own.'}',
                  icon: Icons.shield_outlined,
                  color: AppColors.green,
                  background: AppColors.greenSoft,
                ),
                const FormLabel('Add a website'),
                TextField(key: const Key('web-domain'), controller: _domain, keyboardType: TextInputType.url, decoration: const InputDecoration(hintText: 'For example, example.com')),
                const SizedBox(height: 12),
                FilledButton(key: const Key('block-website'), style: FilledButton.styleFrom(backgroundColor: AppColors.navy), onPressed: () => _add('block'), child: const Text('Block website')),
                const SizedBox(height: 10),
                OutlinedButton(key: const Key('allow-website'), onPressed: () => _add('allow'), child: const Text('Always allow')),
                const SizedBox(height: 18),
                const Text('Your list', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                if (rules.isEmpty)
                  const AppCard(child: Text('No websites added yet.', style: TextStyle(color: AppColors.muted)))
                else
                  MenuGroup(children: [
                    for (final r in rules)
                      MenuRow(
                        icon: r['action'] == 'block' ? Icons.close : Icons.check,
                        title: '${r['domain']}',
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          StatusPill(r['action'] == 'block' ? 'Blocked' : 'Allowed', color: r['action'] == 'block' ? AppColors.red : AppColors.green),
                          IconButton(icon: const Icon(Icons.delete_outline, color: AppColors.muted), onPressed: () => _do(() => _state.api.deleteWebRule(widget.linkId, '${r['id']}'))),
                        ]),
                      ),
                  ]),
                const SizedBox(height: 18),
                const Text('Blocked attempts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                if (alerts.isEmpty) const Text('Nothing was blocked recently.', style: TextStyle(color: AppColors.muted, fontSize: 16)),
                if (alerts.isNotEmpty)
                  MenuGroup(children: [
                    for (final a in alerts)
                      MenuRow(
                        icon: Icons.block,
                        title: '${a['domain']}',
                        subtitle: DateFormat('d MMM, h:mm a').format(DateTime.parse('${a['at']}').toLocal()),
                        trailing: const SizedBox.shrink(),
                      ),
                  ]),
              ]),
            );
          },
        ),
      );
}
