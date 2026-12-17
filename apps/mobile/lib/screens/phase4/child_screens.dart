import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/phase4_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import 'phase4_common.dart';
import '../phase5/family_screens.dart' show FamilyHubScreen;
import 'services_screens.dart';

void _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

const _chev = Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26);

/// Child Safety (design 75): the children you watch over, school updates and family safety.
/// A child accepts a link on their own phone ("I'm the child" below).
class ChildSafetyScreen extends StatefulWidget {
  const ChildSafetyScreen({super.key});
  @override
  State<ChildSafetyScreen> createState() => _ChildSafetyScreenState();
}

class _ChildSafetyScreenState extends State<ChildSafetyScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();

  Future<void> _add() async {
    final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const LinkChildScreen()));
    if (ok == true && mounted) setState(() => _k = UniqueKey());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Child safety')),
        body: P4Loader(
          key: _k,
          load: () => _state.api.childLinks(),
          builder: (c, items, reload) => Column(children: [
            Expanded(
              child: RefreshIndicator(
                onRefresh: reload,
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                  if (items.isEmpty)
                    const AppCard(child: EmptyState(icon: Icons.child_care, text: 'No children linked yet.'))
                  else
                    MenuGroup(children: [
                      for (final l in items)
                        InkWell(
                          onTap: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => ChildDetailScreen(link: l)));
                            if (mounted) setState(() => _k = UniqueKey());
                          },
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                            child: Row(children: [
                              Initials('${l['childName']}', size: 54),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('${l['childName']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                                  Text(l['status'] == 'invited' ? 'Waiting for them to accept' : 'Phone ending ${l['childPhoneLast4']}', style: const TextStyle(fontSize: 14.5, color: AppColors.muted)),
                                ]),
                              ),
                              if ((l['unseenAlerts'] as num? ?? 0) > 0) ...[
                                StatusPill('${l['unseenAlerts']} alert(s)', color: AppColors.red),
                                const SizedBox(width: 6),
                              ],
                              StatusPill(l['status'] == 'active' ? 'Linked' : p4Label('${l['status']}'), color: l['status'] == 'active' ? AppColors.green : AppColors.amber),
                              const SizedBox(width: 4),
                              _chev,
                            ]),
                          ),
                        ),
                    ]),
                  const SizedBox(height: 14),
                  MenuGroup(children: [
                    MenuRow(icon: Icons.school_outlined, title: 'School updates', subtitle: 'Arrival and attendance', onTap: () => _push(context, const SchoolsScreen())),
                    MenuRow(icon: Icons.groups_outlined, title: 'Family safety', subtitle: 'Devices, screen time, websites', onTap: () => _push(context, const FamilyHubScreen())),
                    MenuRow(icon: Icons.child_care, title: "I'm the child", subtitle: 'Accept a link from your parent', onTap: () => _push(context, const ChildModeScreen())),
                  ]),
                  const SizedBox(height: 14),
                  const NoticeBox(
                    text: "Alerts depend on the child phone's signal and battery. A child is only linked after they accept on their own phone.",
                    icon: Icons.warning_amber_rounded,
                    color: AppColors.navy,
                    background: AppColors.infoSoft,
                  ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: FilledButton.icon(key: const Key('link-child'), onPressed: _add, icon: const Icon(Icons.add), label: const Text('Link a child')),
            ),
          ]),
        ),
      );
}

/// Link a child (design 76): the child gets a request and must accept it on their phone.
class LinkChildScreen extends StatefulWidget {
  const LinkChildScreen({super.key});
  @override
  State<LinkChildScreen> createState() => _LinkChildScreenState();
}

class _LinkChildScreenState extends State<LinkChildScreen> {
  late final AppState _state = AppScope.read(context);
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter your child\'s name.');
    if (digits.length < 10) return setState(() => _error = 'Enter a 10-digit mobile number.');
    setState(() => _error = null);
    try {
      await _state.api.createChildLink(_state.newId(), _name.text.trim(), '+91${digits.substring(digits.length - 10)}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Link a child')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('Your child gets a request and must accept it on their phone.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
              const SizedBox(height: 16),
              Row(children: [
                const PillChoice(label: "I'm a parent", selected: true, onSelected: _noop),
                const SizedBox(width: 8),
                PillChoice(label: "I'm the child", selected: false, onSelected: (_) => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const ChildModeScreen()))),
              ]),
              const FormLabel('Child name'),
              TextField(key: const Key('child-name'), controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(hintText: 'Enter their name')),
              const FormLabel("Child's mobile number"),
              Row(children: [
                Container(
                  height: 54,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20), border: Border.all(color: AppColors.line)),
                  child: const Text('+91', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 10),
                Expanded(child: TextField(key: const Key('child-phone'), controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(hintText: '98765 43210'))),
              ]),
              const SizedBox(height: 14),
              const NoticeBox(
                text: 'Your child always sees when location is shared and can stop it. This is not for watching someone in secret.',
                icon: Icons.visibility_outlined,
                color: AppColors.ink,
                background: AppColors.redSoft,
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
            ]),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: BusyButton(label: 'Send request', onPressed: _send)),
        ]),
      );
}

void _noop(bool _) {}

class ChildDetailScreen extends StatefulWidget {
  const ChildDetailScreen({super.key, required this.link});
  final Map<String, dynamic> link;
  @override
  State<ChildDetailScreen> createState() => _ChildDetailScreenState();
}

class _ChildDetailScreenState extends State<ChildDetailScreen> {
  late final AppState _state = AppScope.read(context);
  late final String _id = '${widget.link['id']}';
  Key _k = UniqueKey();

  void _refresh() => setState(() => _k = UniqueKey());

  Future<void> _addZone() async {
    final name = TextEditingController();
    final (pos, problem) = await p4Position();
    if (!mounted) return;
    if (pos == null) return showInfo(context, problem ?? 'Location not available.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Add a place here'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Name, e.g. School')),
          const SizedBox(height: 8),
          const Text('Uses your current position with a 200 m circle.', style: TextStyle(fontSize: 13, color: AppColors.muted)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save'))],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    try {
      await _state.api.saveChildZone(_id, _state.newId(), {'name': name.text.trim(), 'kind': 'other', 'lat': pos.latitude, 'lng': pos.longitude, 'radiusM': 200});
      _refresh();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final linkActive = widget.link['status'] == 'active';
    return Scaffold(
      appBar: AppBar(title: Text('${widget.link['childName']}')),
      body: P4Loader(
        key: _k,
        load: () async {
          final links = await _state.api.childLinks();
          final link = links.firstWhere((l) => l['id'] == _id, orElse: () => widget.link);
          if (link['status'] != 'active') return (link, <Map<String, dynamic>>[], <Map<String, dynamic>>[]);
          return (link, await _state.api.childZones(_id), await _state.api.childAlerts(_id));
        },
        builder: (c, d, reload) {
          final (link, zones, alerts) = d;
          final last = link['lastLocation'] as Map<String, dynamic>?;
          return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            if (link['status'] == 'invited') const NoticeBox(text: 'Waiting for your child to accept on their phone.'),
            if (link['status'] != 'active' && link['status'] != 'invited') StatusPill(p4Label('${link['status']}')),
            if (link['status'] == 'active') ...[
              AppCard(
                child: last == null
                    ? const Text('No location received yet.', style: TextStyle(fontSize: 16))
                    : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Updated ${ago(DateTime.parse(last['recordedAt'] as String))}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        if (last['stale'] == true) const Text('This is old. Do not treat it as where they are now.', style: TextStyle(color: AppColors.red)),
                        if (last['approximate'] == true) const Text('Approximate: the phone had weak GPS.', style: TextStyle(color: AppColors.muted)),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(onPressed: () => p4Directions(context, (last['lat'] as num).toDouble(), (last['lng'] as num).toDouble()), icon: const Icon(Icons.map_outlined), label: const Text('Open in maps')),
                      ]),
              ),
              const SizedBox(height: 18),
              const Text('Places', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              MenuGroup(children: [
                for (final z in zones)
                  MenuRow(
                    icon: Icons.place_outlined,
                    title: '${z['name']}',
                    subtitle: '${z['radiusM']} m${z['inside'] == true ? ' · child is inside' : ''}',
                    trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () async { try { await _state.api.deleteChildZone(_id, '${z['id']}'); _refresh(); } catch (e) { if (context.mounted) showError(context, e); } }),
                  ),
                MenuRow(icon: Icons.add, title: 'Add a place here', subtitle: '200 m circle', onTap: _addZone),
              ]),
              const SizedBox(height: 18),
              Text('Alerts (${alerts.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              if (alerts.isEmpty)
                const AppCard(child: Text('No alerts.', style: TextStyle(color: AppColors.muted, fontSize: 16)))
              else
                AppCard(
                  child: Column(children: [
                    for (final a in alerts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Padding(padding: const EdgeInsets.only(top: 5), child: Icon(Icons.circle, size: 11, color: a['acknowledged'] == true ? AppColors.muted : AppColors.red)),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${a['title']}', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                              Text(a['approximate'] == true ? '${a['createdAt']} · approximate' : '${a['createdAt']}', style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                            ]),
                          ),
                          if (a['acknowledged'] != true)
                            TextButton(onPressed: () async { try { await _state.api.acknowledgeChildAlert('${a['id']}'); _refresh(); } catch (e) { if (context.mounted) showError(context, e); } }, child: const Text('Got it')),
                        ]),
                      ),
                  ]),
                ),
              const SizedBox(height: 14),
              if (_state.feature4('chhupa_rakshak'))
                OutlinedButton(onPressed: () => _push(context, ChhupaScreen(linkId: _id, childName: '${link['childName'] ?? 'your child'}')), child: const Text('Ask for a location check')),
              if (_state.feature4('cyber_safety')) ...[
                const SizedBox(height: 10),
                OutlinedButton(onPressed: () => _push(context, CyberScreen(linkId: _id)), child: const Text('Cyberbullying check')),
              ],
            ],
            const SizedBox(height: 10),
            if (linkActive || link['status'] == 'invited')
              TextButton(
                onPressed: () async {
                  if (!await confirm(context, 'End this link?', 'You will no longer see this child\'s location or alerts.', yes: 'End link', danger: true)) return;
                  try {
                    await _state.api.revokeChildLink(_id);
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
                child: const Text('End this link', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)),
              ),
            const P4Disclaimer('Alerts depend on the child phone\'s signal and battery. They are not a guarantee of safety.'),
          ]);
        },
      ),
    );
  }
}

/// Child mode: accept a link, a big SOS, and (while this screen is open and sharing is on) post location.
class ChildModeScreen extends StatefulWidget {
  const ChildModeScreen({super.key});
  @override
  State<ChildModeScreen> createState() => _ChildModeScreenState();
}

class _ChildModeScreenState extends State<ChildModeScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _post() async {
    final (pos, _) = await p4Position();
    if (pos == null) return;
    try {
      await _state.api.postChildLocation(pos.latitude, pos.longitude, pos.accuracy, pos.timestamp);
    } catch (_) {}
  }

  void _syncTimer(bool sharing) {
    if (sharing && _timer == null) {
      _post();
      _timer = Timer.periodic(const Duration(minutes: 2), (_) => _post());
    } else if (!sharing) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _answer(String id, bool accept) async {
    try {
      await _state.api.answerChildInvitation(id, accept);
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Child mode')),
        body: P4Loader(
          key: _k,
          load: () => _state.api.childInvitations(),
          builder: (c, d, reload) {
            final invites = ((d['invitations'] as List?) ?? const []).cast<Map>();
            final parents = ((d['linkedParents'] as List?) ?? const []).cast<Map>();
            WidgetsBinding.instance.addPostFrameCallback((_) => _syncTimer(d['sharing'] == true));
            return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
              if (parents.isNotEmpty) ...[
                const SizedBox(height: 24),
                Center(
                  child: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(color: AppColors.redSoft, borderRadius: BorderRadius.circular(28)),
                    child: const Icon(Icons.groups_outlined, size: 48, color: AppColors.red),
                  ),
                ),
                const SizedBox(height: 20),
                Text('Linked with ${parents.first['parentName']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                const Text('Your parent can see your location while this screen is open. You can stop this at any time.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
                const SizedBox(height: 24),
                MenuGroup(children: [
                  MenuRow(icon: Icons.place_outlined, title: 'Location', subtitle: 'Shared with your parent', trailing: const StatusPill('On', color: AppColors.green)),
                  if (_state.feature4('cyber_safety'))
                    for (final p in parents)
                      MenuRow(icon: Icons.shield_outlined, title: 'Cyberbullying check', subtitle: 'With ${p['parentName']}', onTap: () => _push(context, CyberScreen(linkId: '${p['id']}'))),
                ]),
                const SizedBox(height: 14),
              ] else
                const SizedBox(height: 8),
              for (final i in invites)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: AppCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${i['parentName']} wants to see where you are.', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                      const SizedBox(height: 4),
                      const Text('If you accept, your location is shared with them. You can stop any time.', style: TextStyle(color: AppColors.muted, height: 1.35)),
                      const SizedBox(height: 12),
                      // Expanded: the app's buttons are full width by default; two in a row without
                      // it broke the layout and left this whole screen blank.
                      Row(children: [
                        Expanded(child: FilledButton(key: Key('accept-${i['id']}'), onPressed: () => _answer('${i['id']}', true), child: const Text('Accept'))),
                        const SizedBox(width: 8),
                        Expanded(child: OutlinedButton(key: Key('decline-${i['id']}'), onPressed: () => _answer('${i['id']}', false), child: const Text('Decline'))),
                      ]),
                    ]),
                  ),
                ),
              if (_state.feature4('chhupa_rakshak')) const ChildMonitoringPanel(),
              if (invites.isEmpty && parents.isEmpty) const EmptyState(icon: Icons.child_care, text: 'No link requests.'),
              const P4Disclaimer('Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.'),
            ]);
          },
        ),
      );
}
