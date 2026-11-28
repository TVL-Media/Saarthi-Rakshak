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

  Future<DateTime?> _pick(DateTime initial) async {
    final d = await showDatePicker(context: context, initialDate: initial, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 3)));
    if (d == null || !mounted) return null;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (t == null) return null;
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final place = TextEditingController();
    var meetAt = DateTime.now().add(const Duration(hours: 1));
    var checkIn = meetAt.add(const Duration(hours: 2));
    var notify = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('New Safe Meeting'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: title, decoration: const InputDecoration(labelText: 'Who or what (e.g. Coffee with a new friend)')),
              TextField(controller: place, decoration: const InputDecoration(labelText: 'Place (optional)')),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Meeting time'),
                subtitle: Text(DateFormat('d MMM, h:mm a').format(meetAt)),
                onTap: () async {
                  final v = await _pick(meetAt);
                  if (v != null) set(() { meetAt = v; if (!checkIn.isAfter(v)) checkIn = v.add(const Duration(hours: 2)); });
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Check in by'),
                subtitle: Text(DateFormat('d MMM, h:mm a').format(checkIn)),
                onTap: () async {
                  final v = await _pick(checkIn);
                  if (v != null) set(() => checkIn = v);
                },
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Tell my guardians now'), value: notify, onChanged: (v) => set(() => notify = v)),
              const Text('If you have not checked in by then, your guardians who accepted are told.', style: TextStyle(fontSize: 13, color: AppColors.muted)),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true) return;
    try {
      await _state.api.createSafeMeeting({
        'id': _state.newId(),
        'title': title.text.trim(),
        if (place.text.trim().isNotEmpty) 'placeLabel': place.text.trim(),
        'meetAt': meetAt.toUtc().toIso8601String(),
        'checkInBy': checkIn.toUtc().toIso8601String(),
        'notifyGuardians': notify,
      });
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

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
        appBar: AppBar(title: const Text('Safe Meetings')),
        floatingActionButton: FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: const Text('New meeting')),
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.safeMeetings(),
          builder: (c, data, reload) {
            final items = ((data['items'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
            return RefreshIndicator(
              onRefresh: reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 90), children: [
                NoticeBox(text: '${data['notice'] ?? 'Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.'}'),
                const SizedBox(height: 12),
                if (items.isEmpty) const EmptyState(icon: Icons.event_available_outlined, text: 'No meetings yet. Add one before you meet someone new.'),
                for (final m in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AppCard(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text('${m['title']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                          StatusPill(p4Label('${m['status']}'.replaceAll('checked_in', 'checked in')),
                              color: m['status'] == 'missed' ? AppColors.red : (m['status'] == 'checked_in' ? AppColors.green : AppColors.muted)),
                        ]),
                        if (m['placeLabel'] != null) Text('${m['placeLabel']}', style: const TextStyle(color: AppColors.muted)),
                        const SizedBox(height: 4),
                        Text('Meeting ${_when('${m['meetAt']}')} · check in by ${_when('${m['checkInBy']}')}', style: const TextStyle(fontSize: 13)),
                        if (m['status'] == 'scheduled' || m['status'] == 'missed') ...[
                          const SizedBox(height: 10),
                          Row(children: [
                            FilledButton(onPressed: () => _act(() => _state.api.checkInSafeMeeting('${m['id']}')), child: const Text("I'm safe: check in")),
                            const SizedBox(width: 8),
                            if (m['status'] == 'scheduled') TextButton(onPressed: () => _act(() => _state.api.cancelSafeMeeting('${m['id']}')), child: const Text('Cancel')),
                          ]),
                        ],
                      ]),
                    ),
                  ),
              ]),
            );
          },
        ),
      );
}
