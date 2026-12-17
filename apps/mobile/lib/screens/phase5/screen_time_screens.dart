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
    final rule = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => const NewScreenRuleScreen()));
    if (rule == null) return;
    try {
      await _state.api.addScreenRule(widget.linkId, {'id': _state.newId(), ...rule});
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
            return Column(children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                    if ((d['androidDevices'] as num? ?? 0) == 0)
                      const NoticeBox(text: 'No Android child phone is paired yet. Pair one in Devices. Screen time is not available on iPhone.')
                    else if (reporting == 0)
                      const NoticeBox(text: 'The child phone has not turned on "Usage access" yet, so no screen time can be shown. Ask them to turn it on in Family Safety → This is my child phone.'),
                    const SizedBox(height: 8),
                    Text('${_mins(d['todayMinutes'] as num? ?? 0)} today', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    AppCard(
                      child: days.isEmpty
                          ? const Text('No days yet.', style: TextStyle(color: AppColors.muted))
                          : SizedBox(
                              height: 130,
                              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                for (final (n, x) in days.indexed)
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 6),
                                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                                        Container(
                                          height: 8 + 88 * ((x['minutes'] as num) / maxM).toDouble(),
                                          decoration: BoxDecoration(
                                            color: n == days.length - 1 ? AppColors.red : const Color(0xFFC5CFDD),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(_dayLetter('${x['day']}'), style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
                                      ]),
                                    ),
                                  ),
                              ]),
                            ),
                    ),
                    const SizedBox(height: 18),
                    const Text('Most used today', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    if (top.isEmpty)
                      const AppCard(child: Text('Nothing yet.', style: TextStyle(color: AppColors.muted)))
                    else
                      MenuGroup(children: [
                        for (final a in top)
                          MenuRow(
                            icon: switch ('${a['category']}') { 'game' => Icons.star_outline, 'social' => Icons.chat_bubble_outline, _ => Icons.play_circle_outline },
                            title: '${a['label']}',
                            trailing: Text(_mins(a['minutes'] as num), style: const TextStyle(fontSize: 15.5, color: AppColors.muted)),
                          ),
                      ]),
                    const SizedBox(height: 18),
                    const Text('Rules', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    if (rules.isEmpty)
                      const AppCard(child: Text('No rules yet.', style: TextStyle(color: AppColors.muted)))
                    else
                      MenuGroup(children: [
                        for (final r in rules)
                          MenuRow(
                            icon: r['ruleType'] == 'bedtime' ? Icons.nightlight_outlined : Icons.schedule,
                            title: _ruleText(r),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              Switch(value: r['enabled'] == true, onChanged: (v) => _do(() => _state.api.toggleScreenRule(widget.linkId, '${r['id']}', v))),
                              IconButton(icon: const Icon(Icons.delete_outline, color: AppColors.muted), onPressed: () => _do(() => _state.api.deleteScreenRule(widget.linkId, '${r['id']}'))),
                            ]),
                          ),
                      ]),
                    P4Disclaimer('${d['notice'] ?? 'Screen time comes from Android and can be a few minutes late.'}'),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: FilledButton.icon(key: const Key('new-rule'), onPressed: _addRule, icon: const Icon(Icons.add), label: const Text('New rule')),
              ),
            ]);
          },
        ),
      );
}

String _dayLetter(String iso) {
  final d = DateTime.tryParse(iso);
  return d == null ? '' : 'MTWTFSS'[d.weekday - 1];
}

/// New rule (design 84): one screen; pops with the rule for the server.
class NewScreenRuleScreen extends StatefulWidget {
  const NewScreenRuleScreen({super.key});
  @override
  State<NewScreenRuleScreen> createState() => _NewScreenRuleScreenState();
}

class _NewScreenRuleScreenState extends State<NewScreenRuleScreen> {
  String _type = 'daily_limit';
  String _category = 'game';
  final _limit = TextEditingController(text: '120');
  final _app = TextEditingController();
  TimeOfDay _start = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 6, minute: 30);

  @override
  void dispose() {
    _limit.dispose();
    _app.dispose();
    super.dispose();
  }

  String _fmt(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Widget _timeBox(String text, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: InputDecorator(decoration: const InputDecoration(), child: Text(text, style: const TextStyle(fontSize: 16))),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('New rule')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('Your child sees this rule on their phone. Android only.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
              const FormLabel('Rule type'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (v, l) in const [('daily_limit', 'Total time'), ('app_limit', 'One app'), ('category_limit', 'Kind of app'), ('bedtime', 'Bedtime')])
                  PillChoice(label: l, selected: _type == v, onSelected: (_) => setState(() => _type = v)),
              ]),
              if (_type == 'category_limit') ...[
                const FormLabel('Kind of app'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final x in _categories) PillChoice(label: p4Label(x), selected: _category == x, onSelected: (_) => setState(() => _category = x)),
                ]),
              ],
              if (_type == 'app_limit') ...[
                const FormLabel('App name from the list'),
                TextField(controller: _app, decoration: const InputDecoration(hintText: 'For example, com.game.one')),
              ],
              if (_type != 'bedtime') ...[
                const FormLabel('Minutes a day'),
                TextField(key: const Key('rule-minutes'), controller: _limit, keyboardType: TextInputType.number),
              ] else ...[
                const FormLabel('From'),
                _timeBox(_fmt(_start), () async { final t = await showTimePicker(context: context, initialTime: _start); if (t != null) setState(() => _start = t); }),
                const FormLabel('Until'),
                _timeBox(_fmt(_end), () async { final t = await showTimePicker(context: context, initialTime: _end); if (t != null) setState(() => _end = t); }),
              ],
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: FilledButton(
              key: const Key('save-rule'),
              onPressed: () => Navigator.pop(context, {
                'ruleType': _type,
                if (_type == 'category_limit') 'category': _category,
                if (_type == 'app_limit') 'app': _app.text.trim(),
                if (_type != 'bedtime') 'limitMinutes': int.tryParse(_limit.text.trim()) ?? 0,
                if (_type == 'bedtime') 'startTime': _fmt(_start),
                if (_type == 'bedtime') 'endTime': _fmt(_end),
              }),
              child: const Text('Save rule'),
            ),
          ),
        ]),
      );
}
