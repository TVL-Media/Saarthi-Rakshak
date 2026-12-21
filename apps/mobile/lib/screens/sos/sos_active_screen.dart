import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../phase4/services_screens.dart';
import '../../widgets/common.dart';
import 'recordings_screen.dart';
import 'sos_photos.dart';

/// SOS active (design: "Live Location Sharing"). Status comes from the engine (works offline) and,
/// when online, the guardians' status from the server.
class SosActiveScreen extends StatefulWidget {
  const SosActiveScreen({super.key, required this.sosId});
  final String sosId;

  @override
  State<SosActiveScreen> createState() => _SosActiveScreenState();
}

class _SosActiveScreenState extends State<SosActiveScreen> with WidgetsBindingObserver {
  Sos? _sos;
  Timer? _poll;
  Timer? _tick;
  final DateTime _openedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _load());
    // Every second: the recorded time counts up while recording.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the app's settings: start audio / location if they are allowed now.
    if (state == AppLifecycleState.resumed) AppScope.read(context).engine.resume().catchError((_) {});
  }

  Future<void> _load() async {
    final state = AppScope.read(context);
    try {
      final sos = await state.api.sos(widget.sosId);
      if (!mounted) return;
      setState(() => _sos = sos);
      // Ended on the server (History, another phone) while this phone still runs it: stop here too.
      // Asked again until the engine has stopped.
      if (sos.status != 'active' && state.engineState.sosId != widget.sosId) _poll?.cancel();
      await state.endIfEndedOnServer(sos).catchError((_) {});
    } on ApiException {
      // Not on the server yet (offline) — the engine keeps trying.
    }
  }

  Future<void> _safe() async {
    final ok = await confirm(context, 'Are you safe?', 'Your guardians will get “I am safe”, and sharing stops.', yes: 'I’m safe');
    if (!ok || !mounted) return;
    await AppScope.read(context).endRunningSos(widget.sosId);
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engineState;
    final sos = _sos;
    final guardians = state.guardians.where((g) => g.status != 'declined').toList();
    final startedAt = sos?.startedAt ?? (engine.sosId == widget.sosId ? engine.sosStartedAt : null) ?? _openedAt;
    final waitMinutes = state.me?.rule('sos.no_response_minutes', 5) ?? 5;
    final nobodyResponding = !(sos?.anyoneResponding ?? false);
    final call112Big = guardians.isEmpty || (nobodyResponding && DateTime.now().difference(startedAt).inMinutes >= waitMinutes);
    final ended = sos != null && sos.status != 'active' || (engine.sosId != widget.sosId && sos?.status == 'ended');
    if (ended) return _endedScreen(state, startedAt);

    final told = sos?.guardians.where((g) => g.alertedAt != null).length ??
        guardians.where((g) => engine.simSmsSentTo.contains(g.id)).length;
    final total = sos?.guardians.length ?? guardians.length;
    final responding = sos?.guardians.where((g) => g.respondingAt != null).map((g) => g.name.split(' ').first).toList() ?? const <String>[];
    final seen = sos?.guardians
            .where((g) => g.respondingAt == null && g.openedAt != null)
            .map((g) => g.name.split(' ').first)
            .toList() ??
        const <String>[];
    final guardianLine = [
      if (responding.isNotEmpty) '${responding.join(', ')} ${responding.length == 1 ? 'is' : 'are'} coming',
      if (seen.isNotEmpty) '${seen.join(', ')} ${seen.length == 1 ? 'has' : 'have'} seen it',
    ].join('. ');
    final elapsed = DateTime.now().difference(startedAt);
    final mm = elapsed.inMinutes.toString().padLeft(2, '0');
    final ss = (elapsed.inSeconds % 60).toString().padLeft(2, '0');
    final rec = engine.audioRecorded(DateTime.now());

    return Scaffold(
      backgroundColor: const Color(0xFF13040A),
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.3),
            radius: 1.2,
            colors: [Color(0xFF7A0A1D), Color(0xFF4A0612), Color(0xFF13040A)],
            stops: [0, 0.5, 1],
          ),
        ),
        child: SafeArea(
          child: Column(children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 12),
                children: [
                  const Text('Help is on the way',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
                  const SizedBox(height: 8),
                  Text('SOS active for $mm:$ss',
                      textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18)),
                  const SizedBox(height: 24),
                  Container(
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(28)),
                    child: Column(children: [
                      _DarkRow(
                        icon: Icons.group_outlined,
                        title: 'Guardians told',
                        text: guardianLine.isNotEmpty
                            ? guardianLine
                            : (total == 0 ? 'No guardian to alert' : (engine.sosSentToServer ? 'Checking…' : 'Sending to your guardians…')),
                        pill: total == 0 ? null : '$told of $total',
                      ),
                      _DarkRow(
                        icon: engine.locationOff ? Icons.location_off : Icons.location_on_outlined,
                        title: 'Live location',
                        text: engine.locationOff
                            ? 'Location is off. Turn it on so guardians can find you'
                            : engine.lastFixAt == null
                                ? 'Finding your location…'
                                : 'Being shared now',
                        pill: engine.locationOff ? 'Off' : 'On',
                        bad: engine.locationOff,
                      ),
                      _DarkRow(
                        key: const Key('audio-row'),
                        icon: Icons.mic_none,
                        title: engine.audioOff
                            ? 'Audio off'
                            : engine.recording
                                ? 'Recording audio'
                                : (engine.audioError != null ? 'Audio could not start' : 'Starting audio…'),
                        text: engine.audioOff
                            ? 'Allow the microphone in App permissions'
                            : engine.recording
                                ? 'Only you can listen · ${rec.inMinutes.toString().padLeft(2, '0')}:${(rec.inSeconds % 60).toString().padLeft(2, '0')}'
                                : (engine.audioError != null ? '${engine.audioError}. Trying again…' : 'Only you can listen'),
                        pill: engine.recording ? 'On' : 'Off',
                        bad: !engine.recording,
                        chevron: engine.audioClips > 0,
                        onTap: engine.audioClips > 0
                            ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => RecordingsScreen(sosId: widget.sosId)))
                            : null,
                      ),
                      if (state.feature('photos'))
                        _DarkRow(
                          icon: Icons.photo_camera_outlined,
                          title: 'Photos',
                          text: 'Sent to your guardians',
                          pill: 'On',
                          chevron: true,
                          last: true,
                          onTap: () => Navigator.push(
                              context, MaterialPageRoute(builder: (_) => SosPhotosScreen(sosId: widget.sosId, startedAt: startedAt))),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 18),
                  const Text('Police are not contacted automatically. Call 112 if you need them.',
                      style: TextStyle(color: Colors.white, fontSize: 17, height: 1.35)),
                  if (!engine.online || !engine.sosSentToServer) ...[
                    const SizedBox(height: 12),
                    Text(
                      engine.simSmsSentTo.isNotEmpty
                          ? 'No internet. SOS sent by SMS from your phone. Retrying the server…'
                          : 'Connecting… If there is no internet, your SOS goes out by SMS.',
                      style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 15, height: 1.35),
                    ),
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const Key('app-permissions'),
                      style: TextButton.styleFrom(padding: const EdgeInsets.only(top: 6), foregroundColor: Colors.white),
                      onPressed: openAppSettings,
                      child: const Text('App permissions (microphone, location)',
                          style: TextStyle(decoration: TextDecoration.underline, fontSize: 15)),
                    ),
                  ),
                  if (AppScope.read(context).feature4('police_handoff')) HandoffStatus(sosId: widget.sosId),
                  // Photos are taken while this screen is open; the grid itself is on the Photos page.
                  Offstage(child: SosPhotos(sosId: widget.sosId, active: true)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Column(children: [
                FilledButton.icon(
                  key: const Key('call-112'),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.ink,
                    minimumSize: Size.fromHeight(call112Big ? 72 : 54),
                  ),
                  onPressed: () => launchUrl(Uri.parse('tel:112')),
                  icon: const Icon(Icons.phone_outlined),
                  label: const Text('Call 112'),
                ),
                const SizedBox(height: 12),
                FilledButton(onPressed: _safe, child: const Text('I’m safe, end SOS')),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  String _what = 'False alarm';

  /// After the SOS (design 28): "You are safe".
  Widget _endedScreen(AppState state, DateTime startedAt) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(flex: 3),
            Center(
              child: Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(color: AppColors.greenSoft, borderRadius: BorderRadius.circular(32)),
                child: const Icon(Icons.check, size: 44, color: AppColors.green),
              ),
            ),
            const SizedBox(height: 24),
            const Text('You are safe',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
            const SizedBox(height: 12),
            const Text('Your guardians were told that the SOS has ended.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
            const Spacer(flex: 4),
            const Text('What happened?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(spacing: 10, children: [
              for (final w in ['False alarm', 'I got help', 'I left safely'])
                ChoiceChip(
                  label: Text(w),
                  selected: _what == w,
                  selectedColor: AppColors.navy,
                  backgroundColor: Colors.white,
                  side: BorderSide.none,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                  labelStyle: TextStyle(color: _what == w ? Colors.white : AppColors.ink, fontWeight: FontWeight.w700, fontSize: 16),
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _what = w),
                ),
            ]),
            const SizedBox(height: 16),
            if (state.feature('vault'))
              FilledButton(
                key: const Key('sos-to-vault'),
                style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
                onPressed: () => saveSosToVault(context, widget.sosId, startedAt),
                child: const Text('Save photos and audio'),
              ),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst), child: const Text('Back to home')),
          ]),
        ),
      ),
    );
  }
}

/// A row of the translucent card on the active SOS screen.
class _DarkRow extends StatelessWidget {
  const _DarkRow({
    super.key,
    required this.icon,
    required this.title,
    required this.text,
    this.pill,
    this.bad = false,
    this.chevron = false,
    this.last = false,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String text;
  final String? pill;
  final bool bad;
  final bool chevron;
  final bool last;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Column(children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
            child: Row(children: [
              Icon(icon, color: Colors.white, size: 26),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(text, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 15, height: 1.25)),
                ]),
              ),
              if (pill != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(color: bad ? AppColors.amberSoft : AppColors.greenSoft, borderRadius: BorderRadius.circular(14)),
                  child: Text(pill!,
                      style: TextStyle(color: bad ? AppColors.amber : AppColors.green, fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ],
              if (chevron) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.chevron_right, color: Colors.white, size: 26)),
            ]),
          ),
        ),
        if (!last) Divider(height: 1, indent: 56, endIndent: 14, color: Colors.white.withValues(alpha: 0.18)),
      ]);
}

