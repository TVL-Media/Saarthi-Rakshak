import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api/phase5_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../phase4/phase4_common.dart';

String _when(String iso) => DateFormat('d MMM, h:mm a').format(DateTime.parse(iso).toLocal());

/// Safe Meetings: tell your guardians about a meeting and check in afterwards.
/// If you do not check in, your accepted guardians are told. It is not 24/7 monitoring.
class SafeMeetingsScreen extends StatefulWidget {
  const SafeMeetingsScreen({super.key});
  @override
  State<SafeMeetingsScreen> createState() => _SafeMeetingsScreenState();
}

class _SafeMeetingsScreenState extends State<SafeMeetingsScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();

  Future<void> _add() async {
    final v = await Navigator.push<Map<String, dynamic>>(context, MaterialPageRoute(builder: (_) => const NewSafeMeetingScreen()));
    if (v == null) return;
    try {
      await _state.api.createSafeMeeting({'id': _state.newId(), ...v});
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  void _open(Map<String, dynamic> m) => showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.cream,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
        builder: (sheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${m['title']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              if (m['placeLabel'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('${m['placeLabel']}', style: const TextStyle(color: AppColors.muted, fontSize: 16))),
              const SizedBox(height: 8),
              Text('Meeting ${_when('${m['meetAt']}')}. Check in by ${_when('${m['checkInBy']}')}.', style: const TextStyle(fontSize: 16, height: 1.4)),
              if (m['status'] == 'scheduled' || m['status'] == 'missed') ...[
                const SizedBox(height: 18),
                FilledButton(
                  onPressed: () {
                    Navigator.pop(sheet);
                    _act(() => _state.api.checkInSafeMeeting('${m['id']}'));
                  },
                  child: const Text("I'm safe: check in"),
                ),
                if (m['status'] == 'scheduled') ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: () {
                      Navigator.pop(sheet);
                      _act(() => _state.api.cancelSafeMeeting('${m['id']}'));
                    },
                    child: const Text('Cancel meeting'),
                  ),
                ],
              ],
            ]),
          ),
        ),
      );

  Future<void> _act(Future<Object?> Function() f) async {
    try {
      await f();
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Safe meetings')),
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.safeMeetings(),
          builder: (c, data, reload) {
            final items = ((data['items'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
            return Column(children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                    const Text('Add a meeting before you see someone new. If you do not check in, your guardians are told.',
                        style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
                    const SizedBox(height: 14),
                    if (items.isEmpty) const EmptyState(icon: Icons.event_available_outlined, text: 'No meetings yet. Add one before you meet someone new.'),
                    if (items.isNotEmpty)
                      MenuGroup(children: [
                        for (final m in items)
                          MenuRow(
                            icon: Icons.person_outline,
                            title: '${m['title']}',
                            subtitle: [if (m['placeLabel'] != null) '${m['placeLabel']}', 'Meeting ${_when('${m['meetAt']}')}. Check in by ${_when('${m['checkInBy']}')}'].join('. '),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              StatusPill(
                                switch ('${m['status']}') {
                                  'scheduled' => 'Upcoming',
                                  'checked_in' => 'Ended safe',
                                  'missed' => 'Missed',
                                  final o => p4Label(o),
                                },
                                color: m['status'] == 'missed' ? AppColors.red : (m['status'] == 'checked_in' ? AppColors.green : (m['status'] == 'scheduled' ? AppColors.amber : AppColors.muted)),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                            ]),
                            onTap: () => _open(m),
                          ),
                      ]),
                    const SizedBox(height: 12),
                    Text('${data['notice'] ?? 'Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.'}',
                        style: const TextStyle(color: AppColors.muted, fontSize: 13.5, height: 1.4)),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: FilledButton(key: const Key('new-meeting'), onPressed: _add, child: const Text('New safe meeting')),
              ),
            ]);
          },
        ),
      );
}

/// New safe meeting form (design 59). Pops with the values the server needs.
class NewSafeMeetingScreen extends StatefulWidget {
  const NewSafeMeetingScreen({super.key});
  @override
  State<NewSafeMeetingScreen> createState() => _NewSafeMeetingScreenState();
}

class _NewSafeMeetingScreenState extends State<NewSafeMeetingScreen> {
  final _title = TextEditingController();
  final _place = TextEditingController();
  late DateTime _meetAt = DateTime.now().add(const Duration(hours: 1));
  late DateTime _checkIn = _meetAt.add(const Duration(hours: 2));
  bool _notify = true;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    super.dispose();
  }

  Future<DateTime?> _pick(DateTime initial) async {
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 3)));
    if (d == null || !mounted) return null;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (t == null) return null;
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  Widget _box(String text, VoidCallback onTap, {Key? key}) => InkWell(
        key: key,
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: InputDecorator(decoration: const InputDecoration(), child: Text(text, style: const TextStyle(fontSize: 16))),
      );

  void _save() {
    if (_title.text.trim().isEmpty) return setState(() => _error = 'Write who or what you are meeting.');
    if (!_checkIn.isAfter(_meetAt)) return setState(() => _error = 'Check in after the meeting time.');
    Navigator.pop(context, {
      'title': _title.text.trim(),
      if (_place.text.trim().isNotEmpty) 'placeLabel': _place.text.trim(),
      'meetAt': _meetAt.toUtc().toIso8601String(),
      'checkInBy': _checkIn.toUtc().toIso8601String(),
      'notifyGuardians': _notify,
    });
  }

  @override
  Widget build(BuildContext context) {
    final f = DateFormat('d MMM, h:mm a');
    return Scaffold(
      appBar: AppBar(title: const Text('New safe meeting')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            const FormLabel('Who or what'),
            TextField(key: const Key('meeting-title'), controller: _title, decoration: const InputDecoration(hintText: 'For example, coffee with a new friend')),
            const FormLabel('Where (optional)'),
            TextField(controller: _place, decoration: const InputDecoration(hintText: 'Search area, place or address')),
            const FormLabel('Meeting time'),
            _box(f.format(_meetAt), () async {
              final v = await _pick(_meetAt);
              if (v != null) setState(() { _meetAt = v; if (!_checkIn.isAfter(v)) _checkIn = v.add(const Duration(hours: 2)); });
            }),
            const FormLabel('Check in by'),
            _box(f.format(_checkIn), () async {
              final v = await _pick(_checkIn);
              if (v != null) setState(() => _checkIn = v);
            }),
            const Padding(padding: EdgeInsets.only(top: 6), child: Text('If you have not checked in by then, your guardians who accepted are told.', style: TextStyle(color: AppColors.muted, fontSize: 14))),
            const SizedBox(height: 10),
            AppCard(
              padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
              child: SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tell my guardians now', style: TextStyle(fontWeight: FontWeight.w700)), value: _notify, onChanged: (v) => setState(() => _notify = v)),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: FilledButton(key: const Key('save-meeting'), onPressed: _save, child: const Text('Save meeting'))),
      ]),
    );
  }
}
