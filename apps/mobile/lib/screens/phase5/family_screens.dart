import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../api/phase4_api.dart';
import '../../api/phase5_api.dart';
import '../../engine/family_bridge.dart';
import '../../engine/family_sync.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../phase4/phase4_common.dart';
import 'ai_check_screen.dart';
import 'screen_time_screens.dart';
import 'web_protection_screens.dart';

void _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

/// Family Safety hub: a parent chooses a child and sees devices, screen time and website protection.
/// A child phone pairs with a one-time code from the parent and shows what it shares.
class FamilyHubScreen extends StatelessWidget {
  const FamilyHubScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Family safety')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
          const Text("Manage your children's phones in one place.", style: TextStyle(fontSize: 17, color: AppColors.muted)),
          const SizedBox(height: 14),
          MenuGroup(children: [
            MenuRow(icon: Icons.family_restroom, title: "I'm a parent", subtitle: 'Devices, screen time, websites', onTap: () => _push(context, const ParentFamilyScreen())),
            MenuRow(icon: Icons.phone_android, title: 'This is my child phone', subtitle: 'Pair this phone with a parent', onTap: () => _push(context, const ChildPhoneScreen())),
          ]),
          const SizedBox(height: 14),
          const NoticeBox(
            text: 'Everything here is set up by a parent and is shown to the child on their phone. Nothing is hidden. Locations and results can be late or wrong and are never a guarantee.',
            icon: Icons.warning_amber_rounded,
            color: AppColors.navy,
            background: AppColors.infoSoft,
          ),
        ]),
      );
}

class ParentFamilyScreen extends StatelessWidget {
  const ParentFamilyScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text('My children')),
      body: P4Loader<List<Map<String, dynamic>>>(
        load: () => state.api.childLinks(),
        builder: (c, links, reload) {
          final active = links.where((l) => l['status'] == 'active' || l['status'] == 'accepted').toList();
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
              if (active.isEmpty) const EmptyState(icon: Icons.child_care, text: 'Link a child first in Child Safety. They must accept on their own phone.'),
              if (active.isNotEmpty)
                MenuGroup(children: [
                  for (final l in active)
                    InkWell(
                      onTap: () => _push(context, ChildFamilyScreen(linkId: '${l['id']}', name: '${l['childName']}')),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                        child: Row(children: [
                          Initials('${l['childName']}', size: 54),
                          const SizedBox(width: 14),
                          Expanded(child: Text('${l['childName']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                          const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                        ]),
                      ),
                    ),
                ]),
            ]),
          );
        },
      ),
    );
  }
}

class ChildFamilyScreen extends StatelessWidget {
  ChildFamilyScreen({super.key, required this.linkId, required this.name, FamilyBridge? bridge})
      : _webAvailable = (bridge ?? FamilyBridge()).webFilterAvailable();
  final String linkId;
  final String name;
  // Website protection is not in the Play build (Google Play does not allow its local VPN).
  final Future<bool> _webAvailable;
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: FutureBuilder<bool>(
        future: _webAvailable,
        builder: (context, web) => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
        MenuGroup(children: [
          if (s.feature4('family_devices')) MenuRow(icon: Icons.devices_other, title: 'Devices and permissions', subtitle: 'Pair a phone, see what is on or off', accent: true, onTap: () => _push(context, DevicesScreen(linkId: linkId))),
          if (s.feature4('screen_time')) MenuRow(icon: Icons.timer_outlined, title: 'Screen time and gaming', subtitle: 'Daily time, limits, bedtime', accent: true, onTap: () => _push(context, ScreenTimeScreen(linkId: linkId))),
          if (s.feature4('web_protection') && web.data == true) MenuRow(icon: Icons.shield_outlined, title: 'Website protection', subtitle: 'Block or allow websites', accent: true, onTap: () => _push(context, WebProtectionScreen(linkId: linkId))),
          if (s.feature4('ai_safety')) MenuRow(icon: Icons.fact_check_outlined, title: 'Check a message or link', subtitle: 'Warning signs, with reasons', accent: true, onTap: () => _push(context, AiCheckScreen(linkId: linkId))),
        ]),
      ]),
      ),
    );
  }
}

String _ago(String iso) {
  final d = DateTime.tryParse(iso)?.toLocal();
  if (d == null) return '';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 2) return 'just now';
  if (m < 90) return '$m min ago';
  if (m < 60 * 36) return '${(m / 60).round()} h ago';
  return DateFormat('d MMM').format(d);
}

/// Parent: devices for one child, with the pairing code and permission status.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({super.key, required this.linkId});
  final String linkId;
  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  late final AppState _state = AppScope.read(context);
  Key _k = UniqueKey();

  Future<void> _code() async {
    try {
      final r = await _state.api.newPairingCode(widget.linkId);
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PairPhoneScreen(code: '${r['code']}', minutes: (r['minutes'] as num?)?.toInt() ?? 15, onNewCode: () => _state.api.newPairingCode(widget.linkId))),
      );
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _remove(Map<String, dynamic> d) async {
    if (!await confirm(context, 'Remove this phone?', 'It stops sharing with you. Your child can pair it again with a new code.', yes: 'Remove', danger: true)) return;
    try {
      await _state.api.revokeDevice(widget.linkId, '${d['id']}');
      if (mounted) setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Devices')),
        body: P4Loader<Map<String, dynamic>>(
          key: _k,
          load: () => _state.api.familyDevices(widget.linkId),
          builder: (c, data, reload) {
            final items = ((data['items'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).where((d) => d['status'] != 'revoked').toList();
            final attention = ((data['needsAttention'] as List?) ?? const []).map((e) => '$e').toList();
            return Column(children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: reload,
                  child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                    if (attention.isNotEmpty) NoticeBox(text: attention.join('\n'), color: AppColors.red, background: AppColors.redSoft, icon: Icons.warning_amber_rounded),
                    if (attention.isNotEmpty) const SizedBox(height: 12),
                    if (items.isEmpty) const EmptyState(icon: Icons.phone_android, text: 'No phone paired yet. Tap "Pair a phone" and enter the code on your child\'s phone.'),
                    for (final d in items) _DeviceCard(d: d, onRemove: () => _remove(d)),
                  ]),
                ),
              ),
              Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: FilledButton(key: const Key('pair-phone'), onPressed: _code, child: const Text('Pair a phone'))),
            ]);
          },
        ),
      );
}

/// Pair a phone (design 82): the one-time code the child enters on their phone.
class PairPhoneScreen extends StatefulWidget {
  const PairPhoneScreen({super.key, required this.code, required this.minutes, required this.onNewCode});
  final String code;
  final int minutes;
  final Future<Map<String, dynamic>> Function() onNewCode;
  @override
  State<PairPhoneScreen> createState() => _PairPhoneScreenState();
}

class _PairPhoneScreenState extends State<PairPhoneScreen> {
  late String _code = widget.code;
  late int _minutes = widget.minutes;

  @override
  Widget build(BuildContext context) {
    final shown = _code.length == 6 ? '${_code.substring(0, 3)} ${_code.substring(3)}' : _code;
    return Scaffold(
      appBar: AppBar(title: const Text('Pair a phone')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            const Text('Open Sarthi Rakshak on the child\'s phone, choose "This is my child\'s phone" and enter this code.',
                style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
            const SizedBox(height: 14),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Column(children: [
                SelectableText(shown, key: const Key('pair-code'), style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, letterSpacing: 4, color: AppColors.ink)),
                const SizedBox(height: 6),
                Text('Valid for $_minutes minutes', style: const TextStyle(color: AppColors.muted, fontSize: 16)),
              ]),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
              onPressed: () => Navigator.pop(context),
              child: const Text("This is my child's phone"),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () async {
                try {
                  final r = await widget.onNewCode();
                  if (mounted) setState(() { _code = '${r['code']}'; _minutes = (r['minutes'] as num?)?.toInt() ?? 15; });
                } catch (e) {
                  if (mounted) showError(context, e);
                }
              },
              child: const Text('Get a new code'),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.d, required this.onRemove});
  final Map<String, dynamic> d;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final perms = ((d['permissions'] as List?) ?? const []).map((e) => (e as Map).cast<String, dynamic>()).toList();
    final caps = ((d['capabilities'] as Map?) ?? const {}).cast<String, dynamic>();
    final unavailable = caps.entries.where((e) => (e.value as Map?)?['available'] == false).toList();
    final online = d['status'] == 'online';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      AppCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Row(children: [
          const IconTile(Icons.phone_outlined, size: 46),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${d['model'] ?? (d['platform'] == 'ios' ? 'iPhone' : 'Android phone')}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              Text('${d['platform'] == 'ios' ? 'iOS' : 'Android'}. Seen ${_ago('${d['lastSeenAt']}')}', style: const TextStyle(color: AppColors.muted, fontSize: 14.5)),
            ]),
          ),
          StatusPill(online ? 'Active' : 'Not seen lately', color: online ? AppColors.green : AppColors.amber),
        ]),
      ),
      const SizedBox(height: 18),
      const Text('On this phone', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      const SizedBox(height: 10),
      MenuGroup(children: [
        for (final p in perms.where((p) => p['applicable'] == true))
          MenuRow(
            icon: Icons.check_circle_outline,
            title: '${p['label']}',
            trailing: StatusPill(
              p['status'] == 'granted' ? 'On' : p4Label('${p['status']}') == 'Unknown' ? 'Unknown' : 'Off',
              color: p['status'] == 'granted' ? AppColors.green : (p['status'] == 'unknown' ? AppColors.muted : AppColors.amber),
            ),
          ),
      ]),
      for (final u in unavailable)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('${p4Label(u.key.replaceAllMapped(RegExp(r'[A-Z]'), (m) => '_${m[0]!.toLowerCase()}'))}: not available on this phone. ${(u.value as Map)['note'] ?? ''}', style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
        ),
      Center(child: TextButton(onPressed: onRemove, child: const Text('Remove this phone', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)))),
    ]);
  }
}

/// Child: pair this phone with a parent's code, switch on what the parent asked for, and see what is shared.
class ChildPhoneScreen extends StatefulWidget {
  const ChildPhoneScreen({super.key});
  @override
  State<ChildPhoneScreen> createState() => _ChildPhoneScreenState();
}

class _ChildPhoneScreenState extends State<ChildPhoneScreen> with WidgetsBindingObserver {
  late final AppState _state = AppScope.read(context);
  late final FamilySync _sync = FamilySync(_state.api);
  final _code = TextEditingController();
  String? _deviceId;
  bool _usage = false;
  bool _web = false;
  bool _webAvailable = false;
  bool _busy = false;
  bool _loaded = false;
  String? _note;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _push2());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final id = await FamilySync.pairedDeviceId();
    final usage = await _sync.bridge.usageGranted();
    final webAvailable = await _sync.bridge.webFilterAvailable();
    final web = webAvailable && await _sync.bridge.webFilterOn();
    if (!mounted) return;
    setState(() { _deviceId = id; _usage = usage; _webAvailable = webAvailable; _web = web; _loaded = true; });
    if (id != null) await _push2();
  }

  Future<void> _push2() async {
    final note = await _sync.run();
    if (!mounted) return;
    if (note != null && note.contains('removed')) setState(() => _deviceId = null);
    setState(() => _note = note);
  }

  Future<void> _pair() async {
    setState(() => _busy = true);
    try {
      final key = await FamilySync.deviceKey(_state.newId);
      final id = _state.newId();
      await _state.api.pairThisDevice({'code': _code.text.trim(), 'id': id, 'deviceKey': key, 'platform': thisPlatform(), 'appVersion': ''});
      await FamilySync.rememberPaired(id);
      _code.clear();
      await _refresh();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleWeb(bool on) async {
    if (!on) {
      await _sync.bridge.stopWebFilter();
    } else {
      try {
        await _sync.refreshWebLists();
      } catch (_) {}
      final ok = await _sync.bridge.startWebFilter();
      if (!ok && mounted) showInfo(context, 'Website protection needs your OK on the next screen.');
    }
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final android = thisPlatform() == 'android';
    final caps = familyCapabilities(thisPlatform());
    return Scaffold(
      appBar: AppBar(title: const Text('This child phone')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (_deviceId == null) ...[
                const NoticeBox(text: 'Ask your parent for a 6-digit code (Family Safety → Devices → Pair a phone), then enter it here.'),
                const SizedBox(height: 12),
                TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: '6-digit code', border: OutlineInputBorder())),
                FilledButton(onPressed: _busy || _code.text.trim().length != 6 ? null : _pair, child: Text(_busy ? 'Pairing…' : 'Pair this phone')),
              ] else ...[
                const AppCard(child: Row(children: [Icon(Icons.verified_user, color: AppColors.green), SizedBox(width: 10), Expanded(child: Text('This phone is paired with your parent.', style: TextStyle(fontWeight: FontWeight.w700)))])),
                const SizedBox(height: 12),
                const SectionLabel('What your parent can see'),
                const AppCard(child: Text('• Which apps were used today and for how long, and games\n• Websites that were blocked on this phone\n• Which of these settings are on or off\n\nYour parent cannot read your messages, see what you do inside apps, or see your passwords.')),
                const SizedBox(height: 12),
                if (android && caps['screenTime']!.available)
                  AppCard(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Screen time (Usage access)'),
                      subtitle: Text(_usage ? 'On' : 'Off. Tap to open Settings and allow Sarthi Rakshak.'),
                      value: _usage,
                      onChanged: (_) async { await _sync.bridge.openUsageSettings(); },
                    ),
                  ),
                if (android && _webAvailable && caps['websiteProtection']!.available) ...[
                  const SizedBox(height: 10),
                  AppCard(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Website protection'),
                      subtitle: Text(_web ? 'On. Only website names are checked.' : 'Off. It uses a local VPN that only reads website names.'),
                      value: _web,
                      onChanged: _toggleWeb,
                    ),
                  ),
                ],
                if (!android)
                  for (final k in ['screenTime', 'websiteProtection'])
                    if (!caps[k]!.available)
                      Padding(padding: const EdgeInsets.only(top: 10), child: NoticeBox(text: '${k == 'screenTime' ? 'Screen time' : 'Website protection'} is not available on iPhone. ${caps[k]!.note ?? ''}')),
                if (_note != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_note!, style: const TextStyle(color: AppColors.muted))),
                const SizedBox(height: 10),
                TextButton(onPressed: _push2, child: const Text('Send an update now')),
              ],
            ]),
    );
  }
}
