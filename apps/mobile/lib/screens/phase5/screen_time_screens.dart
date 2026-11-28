import 'package:flutter/material.dart';

import '../../api/phase5_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../phase4/phase4_common.dart';

String _mins(num m) {
  final v = m.round();
  return v < 60 ? '$v min' : '${v ~/ 60} h ${v % 60} min';
}

const _categories = ['game', 'social', 'video', 'education', 'communication', 'productivity', 'other'];

String _ruleText(Map<String, dynamic> r) {
  switch ('${r['ruleType']}') {
    case 'daily_limit':
      return 'All apps: ${_mins(r['limitMinutes'] as num? ?? 0)} a day';
    case 'category_limit':
      return '${p4Label('${r['category']}')} apps: ${_mins(r['limitMinutes'] as num? ?? 0)} a day';
    case 'app_limit':
      return '${r['app']}: ${_mins(r['limitMinutes'] as num? ?? 0)} a day';
    default:
      return 'Bedtime: ${r['startTime']} to ${r['endTime']}';
  }
}

/// Parent: today's screen time, the last 7 days, gaming time, and rules (limits and bedtime).
/// Android only: an iPhone shows "not available" on the Devices screen, never an empty chart.
class ScreenTimeScreen extends StatefulWidget {
  const ScreenTimeScreen({super.key, required this.linkId});
  final String linkId;
  @override
  State<ScreenTimeScreen> createState() => _ScreenTimeScreenState();
}

class _ScreenTimeScreenState extends State<ScreenTimeScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();

  Future<void> _addRule() async {
    var type = 'daily_limit';
    var category = 'game';
    final limit = TextEditingController(text: '60');
    final app = TextEditingController();
    var start = const TimeOfDay(hour: 22, minute: 0);
    var end = const TimeOfDay(hour: 6, minute: 30);
    String fmt(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('New rule'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Rule'),
                items: const [
                  DropdownMenuItem(value: 'daily_limit', child: Text('Total time a day')),
                  DropdownMenuItem(value: 'category_limit', child: Text('Time for a kind of app (e.g. games)')),
                  DropdownMenuItem(value: 'app_limit', child: Text('Time for one app')),
                  DropdownMenuItem(value: 'bedtime', child: Text('Bedtime')),
                ],
                onChanged: (v) => set(() => type = v ?? type),
              ),
              if (type == 'category_limit')
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: 'Kind of app'),
                  items: [for (final x in _categories) DropdownMenuItem(value: x, child: Text(p4Label(x)))],
                  onChanged: (v) => set(() => category = v ?? category),
                ),
              if (type == 'app_limit') TextField(controller: app, decoration: const InputDecoration(labelText: 'App name from the list, e.g. com.game.one')),
              if (type != 'bedtime') TextField(controller: limit, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Minutes a day')),
              if (type == 'bedtime') ...[
                ListTile(contentPadding: EdgeInsets.zero, title: const Text('From'), subtitle: Text(fmt(start)), onTap: () async { final t = await showTimePicker(context: c, initialTime: start); if (t != null) set(() => start = t); }),
                ListTile(contentPadding: EdgeInsets.zero, title: const Text('Until'), subtitle: Text(fmt(end)), onTap: () async { final t = await showTimePicker(context: c, initialTime: end); if (t != null) set(() => end = t); }),
              ],
              const SizedBox(height: 6),
              const Text('Your child sees this rule on their phone. Android only.', style: TextStyle(fontSize: 13, color: AppColors.muted)),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _state.api.addScreenRule(widget.linkId, {
        'id': _state.newId(),
        'ruleType': type,
        if (type == 'category_limit') 'category': category,
        if (type == 'app_limit') 'app': app.text.trim(),
        if (type != 'bedtime') 'limitMinutes': int.tryParse(limit.text.trim()) ?? 0,
        if (type == 'bedtime') 'startTime': fmt(start),
        if (type == 'bedtime') 'endTime': fmt(end),
      });
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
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
        appBar: AppBar(title: const Text('Screen time')),
        floatingActionButton: FloatingActionButton.extended(onPressed: _addRule, icon: const Icon(Icons.add), label: const Text('New rule')),
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.screenTime(widget.linkId),
          builder: (c, d, reload) {
            List<Map<String, dynamic>> list(Object? v) => ((v as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
            final days = list(d['days']);
            final top = list(d['topApps']);
            final rules = list(d['rules']);
            final maxM = days.fold<num>(1, (a, x) => (x['minutes'] as num) > a ? x['minutes'] as num : a);
            final reporting = (d['devicesReporting'] as num?) ?? 0;
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 90), children: [
                if ((d['androidDevices'] as num? ?? 0) == 0)
                  const NoticeBox(text: 'No Android child phone is paired yet. Pair one in Devices. Screen time is not available on iPhone.')
                else if (reporting == 0)
                  const NoticeBox(text: 'The child phone has not turned on "Usage access" yet, so no screen time can be shown. Ask them to turn it on in Family Safety → This is my child phone.'),
                const SizedBox(height: 12),
                AppCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Today', style: TextStyle(color: AppColors.muted)),
                    Text(_mins(d['todayMinutes'] as num? ?? 0), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                    if (days.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      for (final x in days)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(children: [
                            SizedBox(width: 52, child: Text('${x['day']}'.substring(5), style: const TextStyle(fontSize: 12, color: AppColors.muted))),
                            Expanded(child: LinearProgressIndicator(value: ((x['minutes'] as num) / maxM).toDouble(), minHeight: 8, borderRadius: BorderRadius.circular(4))),
                            const SizedBox(width: 8),
                            Text(_mins(x['minutes'] as num), style: const TextStyle(fontSize: 12)),
                            if ((x['gamingMinutes'] as num) > 0) Text('  🎮 ${_mins(x['gamingMinutes'] as num)}', style: const TextStyle(fontSize: 12)),
                          ]),
                        ),
                    ],
                  ]),
                ),
                const SizedBox(height: 12),
                const SectionLabel('Most used today'),
                if (top.isEmpty) const Text('Nothing yet.', style: TextStyle(color: AppColors.muted)),
                for (final a in top)
                  ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('${a['label']}'), subtitle: Text(p4Label('${a['category']}')), trailing: Text(_mins(a['minutes'] as num))),
                const SizedBox(height: 12),
                const SectionLabel('Rules'),
                if (rules.isEmpty) const Text('No rules yet.', style: TextStyle(color: AppColors.muted)),
                for (final r in rules)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_ruleText(r)),
                    value: r['enabled'] == true,
                    onChanged: (v) => _do(() => _state.api.toggleScreenRule(widget.linkId, '${r['id']}', v)),
                    secondary: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _do(() => _state.api.deleteScreenRule(widget.linkId, '${r['id']}'))),
                  ),
                P4Disclaimer('${d['notice'] ?? 'Screen time comes from Android and can be a few minutes late.'}'),
              ]),
            );
          },
        ),
      );
}
