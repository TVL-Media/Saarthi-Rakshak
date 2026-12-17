import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/phase4_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../phase3/phase3_common.dart';
import 'phase4_common.dart';

/// Safe Place Finder: police, hospitals, pharmacies, petrol pumps, help desks and verified partners
/// near you. A listing is information, not a guarantee that the place is open or safe.
class SafePlacesScreen extends StatefulWidget {
  const SafePlacesScreen({super.key});
  @override
  State<SafePlacesScreen> createState() => _SafePlacesScreenState();
}

class _SafePlacesScreenState extends State<SafePlacesScreen> {
  late final AppState _state = AppScope.read(context);
  static const _cats = {
    null: 'All',
    'police': 'Police',
    'hospital': 'Hospital',
    'pharmacy': 'Pharmacy',
    'petrol': 'Petrol pump',
    'help_desk': 'Help desk',
    'partner': 'Partners',
  };
  String? _cat;
  Position? _pos;
  SafePlaceReply? _reply;
  Object? _error;
  String? _problem;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; _problem = null; });
    if (_pos == null) {
      final (p, why) = await p4Position();
      _pos = p;
      _problem = why;
    }
    if (_pos != null) {
      try {
        _reply = await _state.api.safePlaces(_pos!.latitude, _pos!.longitude, category: _cat);
      } catch (e) {
        _error = e;
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _share(Map<String, dynamic> p) async {
    final url = 'https://www.google.com/maps/search/?api=1&query=${p['lat']},${p['lng']}';
    await launchUrl(Uri.parse('sms:?body=${Uri.encodeComponent("${p['name']}: $url")}'));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Safe places')),
        body: Column(children: [
          SizedBox(
            height: 48,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 20), children: [
              for (final e in _cats.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: PillChoice(label: e.value, selected: _cat == e.key, onSelected: (_) {
                    _cat = e.key;
                    _load();
                  }),
                ),
            ]),
          ),
          const SizedBox(height: 10),
          Expanded(child: _body()),
        ]),
      );

  IconData _icon(String c) => switch (c) {
        'police' => Icons.shield_outlined,
        'hospital' => Icons.add,
        'pharmacy' => Icons.favorite_border,
        'petrol' => Icons.local_gas_station_outlined,
        'help_desk' => Icons.support_agent,
        _ => Icons.place_outlined,
      };

  void _details(Map<String, dynamic> p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.cream,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${p['name']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('${p4Label('${p['category']}')} · ${p4Distance((p['distanceM'] as num?) ?? 0)}', style: const TextStyle(color: AppColors.muted, fontSize: 16)),
              if (p['address'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${p['address']}', style: const TextStyle(fontSize: 16))),
              if (p['hours'] != null) Text('Hours: ${p['hours']}', style: const TextStyle(color: AppColors.muted)),
              if (p['openNow'] != null) Text(p['openNow'] == true ? 'Open now (as listed)' : 'Closed now (as listed)', style: const TextStyle(color: AppColors.muted)),
              if (p['services'] != null) Text('${p['services']}', style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => p4Directions(context, (p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()), child: const Text('Directions')),
              if (p['phone'] != null) ...[
                const SizedBox(height: 10),
                OutlinedButton(onPressed: () => p4Call(context, '${p['phone']}'), child: const Text('Call')),
              ],
              const SizedBox(height: 10),
              OutlinedButton(onPressed: () => _share(p), child: const Text('Share')),
            ]),
          ),
        ),
      );

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_problem != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_problem!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Try again')),
          ]),
        ),
      );
    }
    if (_error != null) {
      return phase4Unavailable(_error!) ? NotAvailableYet(onRetry: _load) : LoadFailed(error: _error!, onRetry: _load);
    }
    final r = _reply!;
    return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
      if (!r.providerAvailable)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NoticeBox(text: r.providerMessage ?? 'Map places are not available right now. Only verified partner places are shown.'),
        ),
      if (r.items.isEmpty)
        const EmptyState(icon: Icons.search_off, text: 'No places found nearby.')
      else
        MenuGroup(children: [
          for (final p in r.items)
            MenuRow(
              icon: _icon('${p['category']}'),
              title: '${p['name']}',
              subtitle: '${p['address'] ?? p4Label('${p['category']}')}. ${p4Distance((p['distanceM'] as num?) ?? 0)}',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                p['verified'] == true ? const StatusPill('Verified', color: AppColors.green) : const StatusPill('Listed'),
                const SizedBox(width: 6),
                const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
              ]),
              onTap: () => _details(p),
            ),
        ]),
      const SizedBox(height: 14),
      NoticeBox(
        text: r.disclaimer ?? 'Listings may be out of date. In an emergency, call 112.',
        icon: Icons.warning_amber_rounded,
        color: AppColors.red,
        background: AppColors.redSoft,
      ),
    ]);
  }
}
