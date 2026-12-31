import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../api/phase2_api.dart';
import '../../state/app_state.dart';
import '../../state/vault_session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';

/// SOS photos are kept on this phone (private app storage) until they are saved into Mere Saboot.
Future<Directory> sosMediaDir(AppState state, String sosId) async {
  final dir = Directory('${(await getApplicationSupportDirectory()).path}/sos_media/${state.me?.id ?? 'none'}/$sosId');
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

/// One photo taken during an SOS.
class _Shot {
  _Shot(this.path, this.camera, this.takenAt, {required this.sent, required this.queued});
  final String path;
  final String camera; // back / front
  final DateTime takenAt;
  final bool sent; // on the guardians' live page
  final bool queued; // the user chose to send it; uploading
  bool get canSend => !sent && !queued;
}

/// Pairs the "Take photos" button may add after the automatic ones (same as MANUAL_EXTRA_PAIRS in the engine).
const manualExtraPhotoPairs = 10;

/// Photos of an SOS (feature 9). The safety engine takes them (back and front, also with the screen
/// off) and keeps them on this phone. They reach the guardians' live page only when the user sends
/// them, during the SOS. This card shows them during the SOS and later in History.
class SosPhotos extends StatefulWidget {
  const SosPhotos({super.key, required this.sosId, required this.active});
  final String sosId;
  final bool active;

  @override
  State<SosPhotos> createState() => _SosPhotosState();
}

class _SosPhotosState extends State<SosPhotos> {
  late final AppState _state = AppScope.read(context);
  List<_Shot> _shots = const [];
  bool _noCamera = false;
  int _countWhenAsked = 0;
  DateTime? _askedAt;
  Timer? _refresh;

  int get _maxPairs => (_state.me?.rule('sos.photo_pairs_max', 3) ?? 3) + manualExtraPhotoPairs;
  int get _pairs => _shots.where((s) => s.camera == 'back').length;

  /// Waiting for the engine after a request (it gives up silently if the camera is busy).
  bool get _taking =>
      _askedAt != null && _shots.length < _countWhenAsked + 2 && DateTime.now().difference(_askedAt!) < const Duration(seconds: 12);

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.active && _state.feature('photos')) _take();
    _refresh = Timer.periodic(const Duration(seconds: 3), (_) => _load());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final shots = <_Shot>[];
    try {
      final dir = await sosMediaDir(_state, widget.sosId);
      for (final f in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.jpg'))) {
        final camera = f.uri.pathSegments.last.split('_').first;
        shots.add(_Shot(f.path, camera, f.statSync().modified,
            sent: File('${f.path}.sent').existsSync(), queued: File('${f.path}.queued').existsSync()));
      }
    } catch (_) {
      return; // e.g. being moved to the vault: read again in a moment
    }
    shots.sort((a, b) => a.takenAt.compareTo(b.takenAt));
    if (mounted) setState(() => _shots = shots);
  }

  Future<void> _take({bool manual = false}) async {
    try {
      final ok = await Permission.camera.request().isGranted;
      if (!mounted) return;
      setState(() {
        _noCamera = !ok;
        if (ok) {
          _askedAt = DateTime.now();
          _countWhenAsked = _shots.length;
        }
      });
      if (ok) await _state.engine.takeSosPhotos(manual: manual);
    } catch (_) {
      if (mounted) setState(() => _askedAt = null);
    }
  }

  /// Only the photos the user picks go to the guardians, and only while the SOS runs.
  Future<void> _send(List<_Shot> shots) async {
    final paths = [for (final s in shots) if (s.canSend) s.path];
    if (paths.isEmpty) return;
    try {
      await _state.engine.sendSosPhotos(paths);
      if (mounted) showInfo(context, paths.length == 1 ? 'Sending the photo to your guardians.' : 'Sending ${paths.length} photos to your guardians.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
    // The engine marks each one ".queued" in a moment; the 3-second refresh then shows "sending".
  }

  void _view(_Shot s) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (viewer) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(title: Text(dateTime(s.takenAt))),
            body: Column(children: [
              Expanded(child: Center(child: InteractiveViewer(child: Image.file(File(s.path))))),
              if (widget.active || s.sent)
                Padding(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.paddingOf(viewer).bottom + 16),
                  child: !s.canSend || !widget.active
                      ? Text(s.sent ? 'Sent to your guardians' : 'Sending to your guardians…',
                          textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15))
                      : SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            key: const Key('sos-photo-send-one'),
                            onPressed: () {
                              Navigator.pop(viewer);
                              _send([s]);
                            },
                            icon: const Icon(Icons.send_outlined),
                            label: const Text('Send to guardians'),
                          ),
                        ),
                ),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (!_state.feature('photos') && _shots.isEmpty) return const SizedBox.shrink();
    final String empty;
    if (!widget.active) {
      empty = 'No photos of this SOS on this phone.';
    } else if (_noCamera) {
      empty = 'The camera is not allowed. Turn it on in App permissions.';
    } else {
      empty = _taking ? 'Taking photos…' : 'No photos yet.';
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_shots.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            empty,
            style: const TextStyle(color: AppColors.muted, fontSize: 16),
          ),
        )
      else
        GridView.count(
          crossAxisCount: 3,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final (i, shot) in _shots.indexed)
              GestureDetector(
                key: Key('sos-photo-$i'),
                onTap: () => _view(shot),
                child: Stack(fit: StackFit.expand, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Image.file(File(shot.path), fit: BoxFit.cover, cacheWidth: 300),
                ),
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: Icon(
                      shot.sent ? Icons.cloud_done : (shot.queued ? Icons.cloud_upload_outlined : Icons.phone_android),
                      key: Key('sos-photo-$i-${shot.sent ? 'sent' : (shot.queued ? 'sending' : 'phone')}'),
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ]),
              ),
          ],
        ),
      if (widget.active && _shots.any((s) => s.canSend)) ...[
        const SizedBox(height: 10),
        FilledButton.icon(
          key: const Key('sos-photos-send-all'),
          onPressed: () => _send(_shots),
          icon: const Icon(Icons.send_outlined),
          label: Text(_shots.where((s) => s.canSend).length == 1
              ? 'Send 1 photo to guardians'
              : 'Send ${_shots.where((s) => s.canSend).length} photos to guardians'),
        ),
      ],
      if (widget.active && _pairs < _maxPairs) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const Key('sos-photos-again'),
          onPressed: _taking ? null : () => _take(manual: true),
          icon: _taking
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.photo_camera_outlined),
          label: Text(_shots.isEmpty ? 'Take photos' : 'Take photos again'),
        ),
      ],
    ]);
  }
}

/// SOS photos (design 34): the photos taken during one SOS and a button to keep them in Mere Saboot.
class SosPhotosScreen extends StatelessWidget {
  const SosPhotosScreen({super.key, required this.sosId, required this.startedAt, this.active = false});
  final String sosId;
  final DateTime startedAt;
  /// Opened from the running SOS: photos can be taken and sent to the guardians.
  final bool active;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('SOS photos')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 16), children: [
            Text(active ? 'Photos of this SOS. Take more, and send the ones you choose to your guardians.' : 'Photos your phone took during the SOS on ${dateTime(startedAt)}.',
                style: const TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
            const SizedBox(height: 16),
            SosPhotos(sosId: sosId, active: active),
            const SizedBox(height: 14),
            const NoticeBox(
              icon: Icons.group_outlined,
              color: AppColors.ink,
              background: AppColors.infoSoft,
              text: 'Photos stay on this phone. Your guardians see only the photos you send.',
            ),
          ]),
        ),
        // Saving moves the photos into the vault, so only after the SOS (they could not be sent then).
        if (state.feature('vault') && !active)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: FilledButton(
              key: const Key('sos-to-vault'),
              onPressed: () => saveSosToVault(context, sosId, startedAt),
              child: const Text('Save to Mere Saboot'),
            ),
          ),
      ]),
    );
  }
}

/// After an SOS: copies its photos and audio into Mere Saboot, in an "SOS" incident.
Future<void> saveSosToVault(BuildContext context, String sosId, DateTime startedAt) async {
  final state = AppScope.read(context);
  final vault = state.vault;
  try {
    final mode = await vault.state();
    if (mode == 'setup' || mode == 'restore') {
      if (context.mounted) showInfo(context, 'Set up Mere Saboot first (Menu → Mere Saboot).');
      return;
    }
    if (!vault.isOpen && !await vault.unlock()) return;
    // The SOS incident: made once, the server links it to this SOS.
    final incidents = await state.api.incidents();
    var incidentId = incidents.where((i) => i.sosId == sosId).firstOrNull?.id;
    if (incidentId == null) {
      incidentId = const Uuid().v4();
      final title = 'SOS on ${dateTime(startedAt)}';
      await state.api.saveIncident(incidentId, 'sos', await vault.lockJson(IncidentDetails(title: title, date: startedAt).toJson()));
    }
    var saved = 0;
    final dir = await sosMediaDir(state, sosId);
    for (final f in dir.listSync().where((f) => f.path.endsWith('.jpg')).toList()) {
      final camera = f.uri.pathSegments.last.startsWith('front') ? 'front' : 'back';
      final taken = (await f.stat()).modified;
      await vault.addFile(
        path: f.path,
        kind: 'photo',
        details: ItemDetails(note: 'SOS photo ($camera camera)', fileName: f.uri.pathSegments.last, mime: 'image/jpeg'),
        incidentId: incidentId,
        sosId: sosId,
        capturedAt: taken,
        deleteSource: true,
      );
      await File('${f.path}.sent').delete().catchError((_) => File(''));
      saved++;
    }
    for (final clip in await state.engine.listClips(sosId: sosId)) {
      final path = await state.engine.exportClip(clip.id);
      if (path == null) continue;
      await vault.addFile(
        path: path,
        kind: 'audio',
        details: ItemDetails(note: 'SOS recording (${clip.seconds} s)', fileName: 'SOS recording ${dateTime(clip.recordedAt)}.m4a', mime: 'audio/mp4'),
        incidentId: incidentId,
        sosId: sosId,
        capturedAt: clip.recordedAt,
        deleteSource: true,
      );
      saved++;
    }
    if (context.mounted) {
      showInfo(context, saved == 0 ? 'Nothing left on this phone to save for this SOS.' : 'Saved $saved item${saved == 1 ? '' : 's'} to Mere Saboot.');
    }
  } on VaultProblem catch (e) {
    if (context.mounted) showInfo(context, e.message);
  } catch (e) {
    if (context.mounted) showError(context, e);
  }
}
