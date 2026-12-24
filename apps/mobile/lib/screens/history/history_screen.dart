import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../sos/recordings_screen.dart';
import '../sos/sos_photos.dart';

String historyTitle(HistoryItem i) {
  if (i.type == 'journey') return 'Journey to ${i.destinationLabel ?? 'destination'}';
  if (i.isTest) return 'Test SOS';
  if (i.status == 'cancelled') return 'SOS cancelled (false alarm)';
  return 'SOS';
}

String historyStatus(HistoryItem i) => switch (i.status) {
      'active' => 'Active now',
      'ended' => i.type == 'sos' ? (i.isTest ? 'Sent' : 'Ended safe') : 'Ended',
      'cancelled' => 'Cancelled in the countdown',
      'arrived' => 'Arrived safely',
      'lost_contact' => 'Lost contact',
      _ => i.status,
    };

/// Colour of a history item's status (red = SOS still active or contact lost, green = safe).
Color historyColor(HistoryItem i) => switch (i.status) {
      'active' || 'lost_contact' => AppColors.red,
      'ended' when i.type == 'sos' && !i.isTest => AppColors.green,
      'arrived' => AppColors.green,
      _ => AppColors.muted,
    };

/// The SOS (red) or journey (green) icon of a history item.
class HistoryIcon extends StatelessWidget {
  const HistoryIcon(this.item, {super.key, this.size = 44});
  final HistoryItem item;
  final double size;

  @override
  Widget build(BuildContext context) => item.type == 'sos'
      ? IconTile(Icons.warning_amber_rounded, color: AppColors.red, background: AppColors.redSoft, size: size)
      : IconTile(Icons.route_outlined, color: AppColors.red, background: AppColors.redSoft, size: size);
}

/// History tab: own SOS events and journeys, newest first, 20 at a time.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.standalone = true, this.onBack});

  /// Back arrow of the tab version.
  final VoidCallback? onBack;

  /// true: opened on its own with a back button ("My journeys"); false: kept inside the Journey tab.
  final bool standalone;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  String? _type = 'journey';
  final _items = <HistoryItem>[];
  String? _cursor;
  bool _loading = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    _items.clear();
    _cursor = null;
    _done = false;
    await _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await AppScope.read(context).api.history(type: _type, cursor: _cursor);
      _items.addAll(page.items);
      _cursor = page.nextCursor;
      _done = page.nextCursor == null;
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = RefreshIndicator(
      onRefresh: _reload,
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.pixels > n.metrics.maxScrollExtent - 300) _more();
          return false;
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Container(
              height: 40,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line, width: 0.8)),
              child: Row(children: [
                for (final (label, type) in [('Journeys', 'journey'), ('SOS alerts', 'sos')])
                  Expanded(
                    child: GestureDetector(
                      key: Key('history-$type'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        if (_type == type) return;
                        setState(() => _type = type);
                        _reload();
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _type == type ? AppColors.navy : Colors.transparent,
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Text(label,
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600, color: _type == type ? Colors.white : AppColors.muted)),
                      ),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 14),
            if (_items.isNotEmpty)
              AppCard(
                padding: EdgeInsets.zero,
                child: Column(children: [
                  for (final (n, i) in _items.indexed) ...[
                    if (n > 0) const Divider(height: 1, indent: 62, endIndent: 14, color: AppColors.line),
                    InkWell(
                      onTap: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (_) => HistoryDetailScreen(item: i)));
                        // It may have been stopped on that screen.
                        if (mounted && i.type == 'sos' && i.status == 'active') await _reload();
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
                        child: Row(children: [
                          HistoryIcon(i, size: 38),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(historyTitle(i),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                              const SizedBox(height: 2),
                              Text.rich(
                                TextSpan(children: [
                                  TextSpan(text: dateTime(i.startedAt), style: const TextStyle(color: AppColors.muted)),
                                  const TextSpan(text: '  ·  ', style: TextStyle(color: AppColors.muted)),
                                  TextSpan(text: historyStatus(i), style: TextStyle(color: historyColor(i), fontWeight: FontWeight.w600)),
                                ]),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ]),
                          ),
                          const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 20),
                        ]),
                      ),
                    ),
                  ],
                ]),
              ),
            if (_loading && _items.isEmpty)
              for (var k = 0; k < 4; k++)
                Container(
                  height: 60,
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(24)),
                ),
            if (_loading && _items.isNotEmpty) const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator())),
            if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.red)),
            if (!_loading && _items.isEmpty && _error == null)
              const EmptyState(icon: Icons.history, text: 'No SOS or journeys yet'),
          ],
        ),
      ),
    );
    if (widget.standalone) {
      return Scaffold(appBar: AppBar(title: const Text('My journeys')), body: list);
    }
    // Inside the Journey tab: its own header with a back arrow to the planner.
    return SafeArea(
      bottom: false,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Row(children: [
            IconButton(
              padding: EdgeInsets.zero,
              onPressed: () => widget.onBack?.call(),
              icon: const Icon(Icons.arrow_back, size: 24, color: AppColors.ink),
            ),
            const SizedBox(width: 8),
            const Text('My journeys', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          ]),
        ),
        Expanded(child: list),
      ]),
    );
  }
}

/// Timeline of one SOS or journey; SOS audio clips can be played on this phone and kept.
class HistoryDetailScreen extends StatefulWidget {
  const HistoryDetailScreen({super.key, required this.item});
  final HistoryItem item;

  @override
  State<HistoryDetailScreen> createState() => _HistoryDetailScreenState();
}

class _HistoryDetailScreenState extends State<HistoryDetailScreen> {
  HistoryDetail? _detail;
  String? _playing;
  bool _stopping = false;

  @override
  void initState() {
    super.initState();
    _engine; // looked up now, while the screen is open
    _load();
  }

  @override
  void dispose() {
    _engine.stopPlayback().catchError((_) {});
    super.dispose();
  }

  late final _engine = AppScope.read(context).engine;

  Future<void> _load() async {
    try {
      final d = await AppScope.read(context).api.historyDetail(widget.item.type, widget.item.id);
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  /// Stops an SOS that is still active, also when this phone is no longer running it.
  Future<void> _safe() async {
    final ok = await confirm(context, 'Are you safe?', 'Your guardians will get “I am safe”, and sharing stops.', yes: 'I’m safe');
    if (!ok || !mounted) return;
    setState(() => _stopping = true);
    try {
      await AppScope.read(context).stopSos(widget.item.id);
      if (mounted) showInfo(context, 'SOS stopped.');
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  Future<void> _play(AudioClip c) async {
    final state = AppScope.read(context);
    try {
      if (_playing == c.id) {
        await state.engine.stopPlayback();
        setState(() => _playing = null);
        return;
      }
      setState(() => _playing = c.id);
      final bytes = await state.api.download(await state.api.clipPlayUrl(c.id));
      await state.engine.playEncrypted(bytes);
    } catch (e) {
      setState(() => _playing = null);
      if (mounted) {
        showInfo(context, e is ApiException ? e.message : 'This recording can only be played on the phone that recorded it.');
      }
    }
  }

  Future<void> _keep(AudioClip c) async {
    try {
      await AppScope.read(context).api.keepClip(c.id, !c.keep);
      await _load();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      appBar: AppBar(title: Text(historyTitle(widget.item))),
      body: d == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                AppCard(
                  child: Row(children: [
                    HistoryIcon(d.item, size: 48),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(dateTime(d.item.startedAt), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        StatusPill(historyStatus(d.item), color: historyColor(d.item)),
                      ]),
                    ),
                  ]),
                ),
                if (d.item.type == 'sos' && d.item.status == 'active') ...[
                  const SizedBox(height: 14),
                  FilledButton(
                    key: const Key('stop-sos'),
                    style: FilledButton.styleFrom(backgroundColor: AppColors.green),
                    onPressed: _stopping ? null : _safe,
                    child: Text(_stopping ? 'Stopping…' : 'I’m safe — stop this SOS'),
                  ),
                ],
                const SizedBox(height: 20),
                if (d.timeline.isNotEmpty)
                  AppCard(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 2),
                    child: Column(children: [
                      for (final (n, e) in d.timeline.indexed)
                        IntrinsicHeight(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            SizedBox(
                              width: 70,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.topLeft,
                                  child: Text(clock(e.at),
                                      maxLines: 1,
                                      style: const TextStyle(color: AppColors.muted, fontSize: 13, height: 1.45)),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 12,
                              child: Column(children: [
                                Container(
                                  width: 12,
                                  height: 12,
                                  margin: const EdgeInsets.only(top: 3),
                                  decoration: BoxDecoration(
                                    color: n == 0 || n == d.timeline.length - 1 ? AppColors.red : Colors.white,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: AppColors.red, width: 2.5),
                                  ),
                                ),
                                if (n < d.timeline.length - 1)
                                  Expanded(child: Container(width: 2, color: AppColors.redSoft)),
                              ]),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 18),
                                child: Text(e.text, style: const TextStyle(fontSize: 15, height: 1.35)),
                              ),
                            ),
                          ]),
                        ),
                    ]),
                  ),
                if (d.item.type == 'sos' && !d.item.isTest) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    key: const Key('phone-recordings'),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => RecordingsScreen(sosId: d.item.id)),
                    ),
                    icon: const Icon(Icons.headphones, color: AppColors.red),
                    label: const Text('Recordings on this phone'),
                  ),
                  const SizedBox(height: 16),
                  SosPhotos(sosId: d.item.id, active: false),
                  if (d.item.status != 'active' && AppScope.of(context).feature('vault'))
                    OutlinedButton.icon(
                      key: const Key('sos-to-vault'),
                      onPressed: () => saveSosToVault(context, d.item.id, d.item.startedAt),
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('Save photos and recording to Mere Saboot'),
                    ),
                ],
                if (d.clips.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const SectionLabel('Audio recordings'),
                  for (final c in d.clips)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: AppCard(
                        padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
                        child: Row(children: [
                          IconButton(
                            icon: Icon(_playing == c.id ? Icons.stop_circle : Icons.play_circle, color: AppColors.red, size: 40),
                            onPressed: () => _play(c),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${clock(c.recordedAt)} · ${c.durationS ?? 30} s', style: const TextStyle(fontWeight: FontWeight.w700)),
                              const SizedBox(height: 2),
                              Text(c.keep ? 'Kept' : 'Deleted on ${dateTime(c.deleteAfter)}', style: const TextStyle(color: AppColors.muted)),
                            ]),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(foregroundColor: AppColors.red),
                            onPressed: () => _keep(c),
                            child: Text(c.keep ? 'Don’t keep' : 'Keep'),
                          ),
                        ]),
                      ),
                    ),
                  const SizedBox(height: 4),
                  const Text('Recordings play only on the phone that recorded them. Nobody else can listen.',
                      style: TextStyle(color: AppColors.muted, fontSize: 13.5, height: 1.4)),
                ],
              ],
            ),
    );
  }
}
