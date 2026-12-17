import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/phase4_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../fakecall/fake_call_screen.dart';
import '../vault/vault_screen.dart';
import 'phase4_common.dart';
import 'safe_places_screen.dart';
import 'tools_screen.dart';

void _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

const _chev = Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26);

/// Women Safety home: guidance, reports, support and legal help, then Call 112.
class WomenSafetyScreen extends StatelessWidget {
  const WomenSafetyScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Women safety')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset('assets/images/women_hero.jpg', height: 190, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
            ),
            const SizedBox(height: 14),
            MenuGroup(children: [
              MenuRow(icon: Icons.description_outlined, title: 'Safety guidance', subtitle: 'Simple steps for common situations', onTap: () => _push(context, const GuidanceScreen())),
              MenuRow(
                key: const Key('women-reports'),
                icon: Icons.warning_amber_rounded,
                title: 'Report harassment',
                subtitle: 'Private by default',
                onTap: () => _push(context, const IncidentListScreen(group: 'women', kinds: ['harassment'])),
              ),
              MenuRow(
                icon: Icons.favorite_border,
                title: 'Support organisations',
                subtitle: 'Counselling and help partners',
                onTap: () => _push(context, const PartnersScreen(kind: 'women_support', title: 'Support organisations')),
              ),
              if (s.feature4('legal_support'))
                MenuRow(icon: Icons.balance, title: 'Legal help', subtitle: 'Find an independent lawyer', onTap: () => _push(context, const PartnersScreen(kind: 'lawyer', title: 'Find a lawyer'))),
              if (s.feature('vault'))
                MenuRow(icon: Icons.lock_outline, title: 'Mere Saboot', subtitle: 'Keep evidence private', onTap: () => _push(context, const VaultScreen())),
            ]),
            const SizedBox(height: 14),
            MenuGroup(label: 'Quick tools', children: [
              if (s.feature4('night_mode')) MenuRow(icon: Icons.nightlight_outlined, title: 'Night mode', subtitle: 'Essential tools on one screen', onTap: () => _push(context, const ToolsScreen())),
              if (s.feature4('safe_places')) MenuRow(icon: Icons.local_police_outlined, title: 'Safe places', subtitle: 'Police, hospitals, help desks', onTap: () => _push(context, const SafePlacesScreen())),
              MenuRow(icon: Icons.phone_in_talk_outlined, title: 'Fake call', subtitle: 'Does not call anyone', onTap: () => _push(context, const FakeCallScreen())),
              const MenuRow(icon: Icons.alt_route, title: 'Safer route', subtitle: 'Not available yet. We do not guess how safe a road is.', trailing: SizedBox()),
            ]),
            const SizedBox(height: 14),
            const NoticeBox(
              text: 'In danger right now? Use SOS or call 112 first.',
              icon: Icons.phone_outlined,
              color: AppColors.ink,
              background: AppColors.redSoft,
            ),
            const SizedBox(height: 10),
            const Text('Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.35)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: FilledButton.icon(
            key: const Key('call-112'),
            onPressed: () => launchUrl(Uri.parse('tel:112')),
            icon: const Icon(Icons.phone_outlined),
            label: const Text('Call 112'),
          ),
        ),
      ]),
    );
  }
}

/// Men's Safety and Legal Support.
class LegalSupportScreen extends StatelessWidget {
  const LegalSupportScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text("Men's safety")),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
        const Text('Workplace reports and disputed allegations. Private by default.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
        const SizedBox(height: 16),
        MenuGroup(children: [
          // One list for every report (the type is chosen with "New report").
          MenuRow(
            key: const Key('men-reports'),
            icon: Icons.business_outlined,
            title: 'Harassment or pressure at work',
            subtitle: 'Make a private record',
            onTap: () => _push(context, const IncidentListScreen(group: 'men', kinds: ['workplace', 'false_accusation'])),
          ),
          MenuRow(
            icon: Icons.description_outlined,
            title: 'A disputed allegation',
            subtitle: 'Keep your own record of events',
            onTap: () => _push(context, const IncidentListScreen(group: 'men', kinds: ['false_accusation', 'workplace'])),
          ),
          MenuRow(icon: Icons.balance, title: 'Find a lawyer', subtitle: 'Independent lawyers', onTap: () => _push(context, const PartnersScreen(kind: 'lawyer', title: 'Find a lawyer'))),
          MenuRow(icon: Icons.track_changes, title: 'Lawyer requests', subtitle: 'Consultations with a lawyer', onTap: () => _push(context, const RequestsScreen())),
          if (s.feature('vault'))
            MenuRow(icon: Icons.lock_outline, title: 'Mere Saboot', subtitle: 'Keep evidence private', onTap: () => _push(context, const VaultScreen())),
        ]),
        const SizedBox(height: 14),
        const NoticeBox(
          text: 'This is your own record. It does not say anyone is guilty or innocent. We connect you with independent lawyers. Sarthi Rakshak does not give legal advice.',
          icon: Icons.balance,
          color: AppColors.navy,
          background: AppColors.infoSoft,
        ),
      ]),
    );
  }
}

// ---- Guidance ----
class GuidanceScreen extends StatelessWidget {
  const GuidanceScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Safety guidance')),
      body: P4Loader(
        load: () => s.api.guidance(),
        builder: (c, r, reload) => Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              if (r.items.isEmpty) const EmptyState(icon: Icons.menu_book_outlined, text: 'No guidance has been published yet.'),
              for (final g in r.items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: AppCard(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${g['title']}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                      Text(p4Label('${g['situation']}'), style: const TextStyle(color: AppColors.muted, fontSize: 14.5)),
                      const SizedBox(height: 12),
                      for (final step in ((g['steps'] as List?) ?? const []))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Padding(padding: EdgeInsets.only(top: 6), child: Icon(Icons.circle, size: 11, color: AppColors.red)),
                            const SizedBox(width: 14),
                            Expanded(child: Text('$step', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600, height: 1.35))),
                          ]),
                        ),
                    ]),
                  ),
                ),
              NoticeBox(text: r.disclaimer ?? p4NotMedical, icon: Icons.warning_amber_rounded, color: AppColors.navy, background: AppColors.infoSoft),
            ]),
          ),
          if (s.feature4('safe_places'))
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: FilledButton(onPressed: () => _push(context, const SafePlacesScreen()), child: const Text('Find a safe place')),
            ),
        ]),
      ),
    );
  }
}

// ---- Partners and requests ----
class PartnersScreen extends StatelessWidget {
  const PartnersScreen({super.key, required this.kind, required this.title});
  final String kind;
  final String title;

  void _open(BuildContext context, Map<String, dynamic> p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.cream,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${p['name']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                if (p['verified'] == true) const StatusPill('Verified', color: AppColors.green),
              ]),
              const SizedBox(height: 4),
              Text('${p4Label('${p['category']}')}${p['city'] != null ? ' · ${p['city']}' : ''}', style: const TextStyle(color: AppColors.muted, fontSize: 16)),
              if (p['services'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${p['services']}', style: const TextStyle(fontSize: 16))),
              if (p['languages'] != null) Text('Languages: ${p['languages']}', style: const TextStyle(color: AppColors.muted)),
              if (p['hours'] != null) Text('Hours: ${p['hours']}', style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  Navigator.pop(sheet);
                  _push(context, RequestFormScreen(kind: kind == 'lawyer' ? 'legal' : 'women_support', partner: p));
                },
                child: const Text('Request help'),
              ),
              if (p['phone'] != null) ...[
                const SizedBox(height: 10),
                OutlinedButton(onPressed: () => p4Call(context, '${p['phone']}'), child: const Text('Call')),
              ],
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    final lawyer = kind == 'lawyer';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: P4Loader(
        load: () => s.api.partners(kind),
        builder: (c, items, reload) => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
          if (lawyer)
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: Text('We connect you with independent lawyers. Sarthi Rakshak does not give legal advice.', style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
            )
          else
            const Padding(
              padding: EdgeInsets.only(bottom: 14),
              child: NoticeBox(
                text: 'Verified means we checked the organisation. It does not guarantee a result.',
                icon: Icons.check,
                color: AppColors.green,
                background: AppColors.greenSoft,
              ),
            ),
          if (items.isEmpty) const EmptyState(icon: Icons.groups_outlined, text: 'No verified partners are listed yet.'),
          if (items.isNotEmpty)
            MenuGroup(children: [
              for (final p in items)
                MenuRow(
                  icon: lawyer ? Icons.balance : Icons.favorite_border,
                  title: '${p['name']}',
                  subtitle: [
                    if (p['languages'] != null) '${p['languages']}',
                    if (p['hours'] != null) '${p['hours']}' else if (p['city'] != null) '${p['city']}',
                  ].join('. '),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    p['verified'] == true ? const StatusPill('Verified', color: AppColors.green) : const StatusPill('Listed'),
                    const SizedBox(width: 6),
                    _chev,
                  ]),
                  onTap: () => _open(context, p),
                ),
            ]),
          if (lawyer)
            const Padding(
              padding: EdgeInsets.only(top: 14),
              child: Text('A Verified badge means we checked the organisation. It is not a guarantee of any result.', style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
            ),
        ]),
      ),
    );
  }
}

class RequestFormScreen extends StatefulWidget {
  const RequestFormScreen({super.key, required this.kind, required this.partner});
  final String kind;
  final Map<String, dynamic> partner;
  @override
  State<RequestFormScreen> createState() => _RequestFormScreenState();
}

class _RequestFormScreenState extends State<RequestFormScreen> {
  late final AppState _state = AppScope.read(context);
  late final String _id = _state.newId();
  final _summary = TextEditingController();
  String _urgency = 'normal';
  String _contact = 'phone';

  @override
  void dispose() {
    _summary.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      final r = await _state.api.createPartnerRequest({
        'id': _id,
        'kind': widget.kind,
        'partnerId': widget.partner['id'],
        'category': widget.partner['category'] ?? 'general',
        'urgency': _urgency,
        'preferredContact': _contact,
        'summary': _summary.text.trim(),
        'sharedItemIds': <String>[],
        'sharedDays': 14,
      });
      if (!mounted) return;
      showInfo(context, 'Request sent. Reference ${r['reference'] ?? ''}');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Request to ${widget.partner['name']}')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const NoticeBox(
                text: 'Only what you write here is shared with this organisation. Your evidence is not shared unless you choose it.',
                icon: Icons.lock_outline,
                color: AppColors.green,
                background: AppColors.greenSoft,
              ),
              const FormLabel('What do you need?'),
              TextField(controller: _summary, minLines: 4, maxLines: 6, maxLength: 1000, decoration: const InputDecoration(hintText: 'Short summary', counterText: '')),
              const Padding(padding: EdgeInsets.only(top: 6), child: Text('Only what you write here is shared.', style: TextStyle(color: AppColors.muted, fontSize: 14))),
              const FormLabel('How urgent is it?'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final u in const ['low', 'normal', 'urgent']) PillChoice(label: p4Label(u), selected: _urgency == u, onSelected: (_) => setState(() => _urgency = u)),
              ]),
              const FormLabel('How should they contact you?'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final u in const ['phone', 'sms', 'any']) PillChoice(label: p4Label(u), selected: _contact == u, onSelected: (_) => setState(() => _contact = u)),
              ]),
              const SizedBox(height: 10),
              const Text('In an emergency call 112. This is not an emergency service.', style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
            ]),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: BusyButton(label: 'Send request', onPressed: _send)),
        ]),
      );
}

class RequestsScreen extends StatelessWidget {
  const RequestsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Lawyer requests')),
      body: P4Loader(
        load: () => s.api.partnerRequests(),
        builder: (c, items, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
            if (items.isEmpty) const EmptyState(icon: Icons.inbox_outlined, text: 'No requests yet.'),
            if (items.isNotEmpty)
              MenuGroup(children: [
                for (final r in items)
                  MenuRow(
                    icon: Icons.balance,
                    title: '${r['partnerName'] ?? 'Request'}',
                    subtitle: '${r['reference'] ?? ''}',
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [StatusPill(p4Label('${r['status']}'), color: AppColors.amber), const SizedBox(width: 6), _chev]),
                    onTap: () => _push(context, RequestDetailScreen(id: '${r['id']}')),
                  ),
              ]),
          ]),
        ),
      ),
    );
  }
}

class RequestDetailScreen extends StatelessWidget {
  const RequestDetailScreen({super.key, required this.id});
  final String id;
  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Request')),
      body: P4Loader(
        load: () => s.api.partnerRequest(id),
        builder: (c, r, reload) => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
          AppCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text('${r['reference'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800))),
                StatusPill(p4Label('${r['status']}'), color: AppColors.amber),
              ]),
              const SizedBox(height: 4),
              Text('${r['partnerName'] ?? ''}', style: const TextStyle(color: AppColors.muted, fontSize: 16)),
            ]),
          ),
          const SizedBox(height: 14),
          const SectionLabel('Progress'),
          AppCard(
            child: Column(children: [
              for (final t in ((r['timeline'] as List?) ?? const []))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Padding(padding: EdgeInsets.only(top: 5), child: Icon(Icons.circle, size: 11, color: AppColors.red)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p4Label('${(t as Map)['status'] ?? t['action'] ?? ''}'), style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                        Text('${t['at'] ?? ''}', style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                      ]),
                    ),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 14),
          if (r['partnerPhone'] != null) OutlinedButton.icon(onPressed: () => p4Call(context, '${r['partnerPhone']}'), icon: const Icon(Icons.call), label: const Text('Call partner')),
          if (r['status'] != 'closed')
            TextButton(
              onPressed: () async {
                if (!await confirm(context, 'Close this request?', 'Sharing stops and the organisation will no longer see your details.', yes: 'Close')) return;
                try {
                  await s.api.closePartnerRequest(id);
                  if (context.mounted) Navigator.pop(context);
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: const Text('Close request', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)),
            ),
          P4Disclaimer('${r['disclaimer'] ?? p4NotMedical}'),
        ]),
      ),
    );
  }
}

// ---- Incident reports ----

/// The report types and how they are named (one list shows them all, each with its type).
const reportKinds = {
  'harassment': 'Harassment report',
  'workplace': 'Workplace report',
  'false_accusation': 'A disputed allegation',
};

/// "My reports": every report of this group in one list, each labelled with its type. "New report"
/// asks for the type when the group has more than one (it used to be two menu rows that opened the
/// same list).
class IncidentListScreen extends StatelessWidget {
  const IncidentListScreen({super.key, required this.group, required this.kinds, this.title = 'My reports'});
  final String group;

  /// The types of report that can be made here, in the order they are offered.
  final List<String> kinds;
  final String title;

  Future<void> _newReport(BuildContext context, Future<void> Function() reload) async {
    var kind = kinds.first;
    if (kinds.length > 1) {
      final chosen = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: AppColors.cream,
        builder: (sheet) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Text('What kind of report?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            for (final k in kinds)
              ListTile(
                key: Key('new-report-$k'),
                leading: Icon(k == 'workplace' ? Icons.business_center_outlined : k == 'false_accusation' ? Icons.gavel : Icons.edit_note, color: AppColors.red),
                title: Text(reportKinds[k] ?? p4Label(k), style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(switch (k) {
                  'workplace' => 'Harassment or pressure at work',
                  'false_accusation' => 'Keep your own record. Nobody is called guilty here.',
                  _ => 'Private by default. Nothing is sent to police.',
                }),
                onTap: () => Navigator.pop(sheet, k),
              ),
            const SizedBox(height: 12),
          ]),
        ),
      );
      if (chosen == null) return;
      kind = chosen;
    }
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => IncidentFormScreen(kind: kind)));
    await reload(); // the new report shows at once
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: P4Loader(
        load: () => s.api.incidentReports(group),
        builder: (c, items, reload) => Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const NoticeBox(
                text: 'Private by default. Nothing is sent to police.',
                icon: Icons.lock_outline,
                color: AppColors.green,
                background: AppColors.greenSoft,
              ),
              const SizedBox(height: 14),
              if (items.isEmpty) const EmptyState(icon: Icons.description_outlined, text: 'No reports yet.'),
              if (items.isNotEmpty)
                MenuGroup(children: [
                  for (final r in items)
                    MenuRow(
                      icon: r['kind'] == 'workplace' ? Icons.business_outlined : r['kind'] == 'false_accusation' ? Icons.description_outlined : Icons.warning_amber_rounded,
                      title: reportKinds['${r['kind']}'] ?? p4Label('${r['kind']}'),
                      subtitle: '${p4Label('${r['category']}')} · ${r['reference'] ?? 'Draft'}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        StatusPill(p4Label('${r['status']}'), color: r['status'] == 'draft' ? AppColors.muted : AppColors.green),
                        const SizedBox(width: 6),
                        _chev,
                      ]),
                      onTap: () async {
                        await Navigator.push(c, MaterialPageRoute(builder: (_) => IncidentFormScreen(kind: '${r['kind']}', existingId: '${r['id']}')));
                        await reload();
                      },
                    ),
                ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: FilledButton(key: const Key('new-report'), onPressed: () => _newReport(c, reload), child: const Text('New report')),
          ),
        ]),
      ),
    );
  }
}

class IncidentFormScreen extends StatefulWidget {
  const IncidentFormScreen({super.key, required this.kind, this.existingId});
  final String kind;
  final String? existingId;
  @override
  State<IncidentFormScreen> createState() => _IncidentFormScreenState();
}

class _IncidentFormScreenState extends State<IncidentFormScreen> {
  late final AppState _state = AppScope.read(context);
  late final String _id = widget.existingId ?? _state.newId();
  final _desc = TextEditingController();
  final _place = TextEditingController();
  final _org = TextEditingController();
  late String _category = widget.kind == 'harassment' ? 'street' : widget.kind == 'workplace' ? 'harassment' : 'allegation';
  String _route = 'private';
  bool _risk = false;
  bool _readOnly = false;
  bool _loading = false;
  DateTime _when = DateTime.now();

  @override
  void initState() {
    super.initState();
    if (widget.existingId != null) _loadExisting();
  }

  Future<void> _loadExisting() async {
    setState(() => _loading = true);
    try {
      final r = await _state.api.incidentReport(_id);
      _desc.text = '${r['description'] ?? ''}';
      _place.text = '${r['placeLabel'] ?? ''}';
      _org.text = '${r['organisation'] ?? ''}';
      _category = '${r['category'] ?? _category}';
      _route = '${r['route'] ?? 'private'}';
      _risk = r['immediateRisk'] == true;
      _readOnly = r['status'] != 'draft';
      final at = r['occurredAt'];
      if (at is String) _when = DateTime.tryParse(at)?.toLocal() ?? _when;
    } catch (e) {
      if (mounted) showError(context, e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  void dispose() {
    _desc.dispose();
    _place.dispose();
    _org.dispose();
    super.dispose();
  }

  Future<void> _save(bool submit) async {
    try {
      final r = await _state.api.saveIncidentReport(_id, {
        'kind': widget.kind,
        'category': _category,
        'occurredAt': _when.toUtc().toIso8601String(),
        'placeLabel': _place.text.trim().isEmpty ? null : _place.text.trim(),
        'description': _desc.text.trim(),
        'immediateRisk': _risk,
        'organisation': _org.text.trim().isEmpty ? null : _org.text.trim(),
        'details': <String, dynamic>{},
        'evidenceItemIds': <String>[],
        'route': _route,
        'submit': submit,
      });
      if (!mounted) return;
      showInfo(context, submit ? 'Saved. Reference ${r['reference'] ?? ''}' : 'Draft saved.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  static const _harassmentKinds = {'physical': 'Physical', 'online': 'Online', 'at_work': 'At work', 'stalking': 'Stalking'};

  @override
  Widget build(BuildContext context) {
    final routes = widget.kind == 'workplace' ? const ['private', 'guardian', 'legal', 'organisation'] : const ['private', 'guardian', 'legal'];
    final title = widget.kind == 'harassment' ? 'Report harassment' : widget.kind == 'workplace' ? 'Workplace report' : 'Disputed allegation';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                  if (_readOnly) const NoticeBox(text: 'This report is submitted and cannot be changed.'),
                  if (!_readOnly)
                    NoticeBox(
                      text: widget.kind == 'false_accusation'
                          ? 'This is your own record of events. It does not say anyone is guilty or innocent.'
                          : 'Private by default. Nothing is sent to police.',
                      icon: widget.kind == 'false_accusation' ? Icons.balance : Icons.lock_outline,
                      color: widget.kind == 'false_accusation' ? AppColors.navy : AppColors.green,
                      background: widget.kind == 'false_accusation' ? AppColors.infoSoft : AppColors.greenSoft,
                    ),
                  if (widget.kind == 'harassment') ...[
                    const FormLabel('What kind of report?'),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      for (final e in _harassmentKinds.entries)
                        PillChoice(label: e.value, selected: _category == e.key, onSelected: (_) { if (!_readOnly) setState(() => _category = e.key); }),
                    ]),
                  ],
                  const FormLabel('When it happened'),
                  InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _readOnly
                        ? null
                        : () async {
                            final d = await showDatePicker(context: context, initialDate: _when, firstDate: DateTime(2020), lastDate: DateTime.now());
                            if (d != null) setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
                          },
                    child: InputDecorator(decoration: const InputDecoration(), child: Text(dateTime(_when), style: const TextStyle(fontSize: 16))),
                  ),
                  const FormLabel('Where (optional)'),
                  TextField(controller: _place, readOnly: _readOnly, decoration: const InputDecoration(hintText: 'Search area, place or address')),
                  if (widget.kind == 'workplace') ...[
                    const FormLabel('Organisation'),
                    TextField(controller: _org, readOnly: _readOnly, decoration: const InputDecoration(hintText: 'Name of the organisation')),
                  ],
                  const FormLabel('What happened?'),
                  TextField(controller: _desc, readOnly: _readOnly, minLines: 4, maxLines: 8, maxLength: 3000, decoration: const InputDecoration(hintText: 'Write what you remember', counterText: '')),
                  const SizedBox(height: 10),
                  AppCard(
                    padding: const EdgeInsets.fromLTRB(16, 4, 10, 4),
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('I am in danger right now', style: TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: const Text('Use SOS or call 112 first.'),
                      value: _risk,
                      onChanged: _readOnly ? null : (v) => setState(() => _risk = v),
                    ),
                  ),
                  const FormLabel('Who can see this'),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final r in routes) PillChoice(label: p4Label(r), selected: _route == r, onSelected: (_) { if (!_readOnly) setState(() => _route = r); }),
                  ]),
                  const SizedBox(height: 10),
                  const Text('Admins cannot read your report. This is not legal advice.', style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
                ]),
              ),
              if (!_readOnly)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Row(children: [
                    Expanded(child: OutlinedButton(onPressed: () => _save(false), child: const Text('Save draft'))),
                    const SizedBox(width: 12),
                    Expanded(child: BusyButton(label: 'Submit', onPressed: () => _save(true))),
                  ]),
                ),
            ]),
    );
  }
}
