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
import '../../widgets/journey_bar.dart' show countScreen, sosScreensOpen;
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
    countScreen(sosScreensOpen, 1);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 8), (_) => _load());
    // Every second: the recorded time counts up while recording.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    countScreen(sosScreensOpen, -1);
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

    final locText = engine.locationOff
        ? 'Location is off'
        : engine.lastFixAt == null
            ? 'Finding your location…'
            : () {
                final sec = DateTime.now().difference(engine.lastFixAt!).inSeconds.clamp(0, 3600);
                return sec < 60 ? 'Location updated $sec seconds ago' : 'Location updated ${sec ~/ 60} min ago';
              }();
    final listed = sos?.guardians ?? const <SosGuardian>[];

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(children: [
        // Red top: "SOS is live" and how long it has run.
        Container(
          width: double.infinity,
          decoration: const BoxDecoration(color: AppColors.red, borderRadius: BorderRadius.vertical(bottom: Radius.circular(28))),
          padding: EdgeInsets.fromLTRB(22, MediaQuery.paddingOf(context).top + 16, 22, 18),
          child: Row(children: [
            // Back: the SOS goes on; a bar at the top of the app opens it again.
            Tooltip(
              message: 'Back',
              child: InkWell(
                key: const Key('sos-back'),
                customBorder: const CircleBorder(),
                onTap: () => Navigator.of(context).maybePop(),
                child: Container(
                  width: 38,
                  height: 38,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: const Icon(Icons.arrow_back, color: AppColors.red, size: 21),
                ),
              ),
            ),
            const Expanded(child: Text('SOS is live', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w700, letterSpacing: -0.3))),
            Text('$mm:$ss', style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w600, letterSpacing: -0.4)),
          ]),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            children: [
              // Where you are: a soft map-style panel, the ring and the last update.
              Container(
                height: 150,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: const Color(0xFFF1EBE2), borderRadius: BorderRadius.circular(24)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(
                    width: 84,
                    height: 84,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: AppColors.red.withValues(alpha: 0.18)),
                    child: Container(
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.red, width: 4)),
                      child: state.localPhoto != null
                          ? CircleAvatar(radius: 29, backgroundImage: MemoryImage(state.localPhoto!))
                          : Initials(state.me?.name ?? '', size: 58),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    constraints: const BoxConstraints(maxWidth: 330),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(engine.locationOff ? Icons.location_off : Icons.location_on_outlined, color: AppColors.red, size: 19),
                      const SizedBox(width: 6),
                      Flexible(child: Text(locText, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500))),
                    ]),
                  ),
                ]),
              ),
              const Text('Alerting your guardians', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
              const SizedBox(height: 4),
              Text(
                total == 0
                    ? 'You have no guardian to alert. Call 112 if you need help.'
                    : responding.isNotEmpty
                        ? '${responding.join(', ')} ${responding.length == 1 ? 'is' : 'are'} coming.'
                        : 'Waiting for a reply. Stay where people can see you.',
                style: const TextStyle(fontSize: 14, color: AppColors.muted, height: 1.35),
              ),
              const SizedBox(height: 10),
              for (final g in listed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(children: [
                    Initials(g.name, size: 50),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(g.name.split(' ').first, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                          Text(
                            g.respondingAt != null ? 'Coming' : g.openedAt != null ? 'Seen' : g.alertedAt != null ? 'Sent' : 'Sending…',
                            style: const TextStyle(fontSize: 14.5, color: AppColors.muted, fontWeight: FontWeight.w500),
                          ),
                        ]),
                        const SizedBox(height: 8),
                        Row(children: [
                          for (final on in [g.alertedAt != null, g.openedAt != null, g.respondingAt != null]) ...[
                            Expanded(
                              child: Container(
                                height: 7,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(color: on ? AppColors.green : const Color(0xFFE9E1D8), borderRadius: BorderRadius.circular(4)),
                              ),
                            ),
                          ],
                        ]),
                      ]),
                    ),
                    const SizedBox(width: 12),
                    Builder(builder: (context) {
                      final phone = state.guardians.where((x) => x.id == g.guardianId).map((x) => x.phone).firstOrNull;
                      if (phone == null || phone.isEmpty) return const SizedBox(width: 46);
                      return InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => launchUrl(Uri(scheme: 'tel', path: phone)),
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: const BoxDecoration(color: AppColors.greenSoft, shape: BoxShape.circle),
                          child: const Icon(Icons.phone_outlined, color: AppColors.green, size: 22),
                        ),
                      );
                    }),
                  ]),
                ),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(22)),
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
                    last: !state.feature('photos'),
                    onTap: engine.audioClips > 0
                        ? () => Navigator.push(context, MaterialPageRoute(builder: (_) => RecordingsScreen(sosId: widget.sosId)))
                        : null,
                  ),
                  if (state.feature('photos'))
                    _DarkRow(
                      key: const Key('photos-row'),
                      icon: Icons.photo_camera_outlined,
                      title: 'Photos',
                      text: 'Take photos · you choose what to send',
                      pill: 'On',
                      chevron: true,
                      last: true,
                      onTap: () => Navigator.push(context,
                          MaterialPageRoute(builder: (_) => SosPhotosScreen(sosId: widget.sosId, startedAt: startedAt, active: true))),
                    ),
                ]),
              ),
              const SizedBox(height: 16),
              const Text('Police are not contacted automatically. Call 112 if you need them.',
                  style: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w600)),
              if (!engine.online || !engine.sosSentToServer) ...[
                const SizedBox(height: 10),
                Text(
                  engine.simSmsSentTo.isNotEmpty
                      ? 'No internet. SOS sent by SMS from your phone. Retrying the server…'
                      : 'Connecting… If there is no internet, your SOS goes out by SMS.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 14.5, height: 1.35),
                ),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('app-permissions'),
                  style: TextButton.styleFrom(padding: const EdgeInsets.only(top: 6), foregroundColor: AppColors.red),
                  onPressed: openAppSettings,
                  child: const Text('App permissions (microphone, location)',
                      style: TextStyle(decoration: TextDecoration.underline, fontSize: 14.5)),
                ),
              ),
              if (AppScope.read(context).feature4('police_handoff')) HandoffStatus(sosId: widget.sosId),
              // Photos are taken while this screen is open; the grid itself is on the Photos page.
              Offstage(child: SosPhotos(sosId: widget.sosId, active: true)),
            ],
          ),
        ),
        Container(
          decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: AppColors.line))),
          padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.paddingOf(context).bottom + 12),
          child: Column(children: [
            FilledButton.icon(
              key: const Key('call-112'),
              style: FilledButton.styleFrom(minimumSize: Size.fromHeight(call112Big ? 72 : 54)),
              onPressed: () => launchUrl(Uri.parse('tel:112')),
              icon: const Icon(Icons.phone_outlined),
              label: const Text('Call 112'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.green, side: const BorderSide(color: AppColors.green, width: 2)),
              onPressed: _safe,
              child: const Text('I’m safe, end SOS'),
            ),
          ]),
        ),
      ]),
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
              Icon(icon, color: AppColors.red, size: 26),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(color: AppColors.ink, fontSize: 15.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(text, style: const TextStyle(color: AppColors.muted, fontSize: 13, height: 1.25)),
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
              if (chevron) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.chevron_right, color: AppColors.red, size: 26)),
            ]),
          ),
        ),
        if (!last) Divider(height: 1, indent: 56, endIndent: 14, color: AppColors.line),
      ]);
}

