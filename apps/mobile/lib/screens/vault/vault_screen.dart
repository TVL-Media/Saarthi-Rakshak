import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../api/api_client.dart';
import '../../api/maps_service.dart';
import '../../api/phase2_api.dart';
import '../../state/app_state.dart';
import '../../state/vault_session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'evidence_screens.dart';
import 'vault_setup_screen.dart';

/// Shown on the vault screens and in onboarding (feature 21).
const vaultTagline = 'Mere Saboot Mere Paas Hai';

/// "Theft · 3 items · 1 waiting to upload": items still on the phone count too.
String incidentSubtitle(Incident i, int waiting) {
  final count = i.itemsCount + waiting;
  return [
    '${incidentKinds[i.kind]}',
    '$count item${count == 1 ? '' : 's'}',
    if (waiting > 0) '$waiting waiting to upload',
  ].join(' · ');
}

const incidentKinds = {
  'blackmail': 'Blackmail',
  'harassment': 'Harassment',
  'physical': 'Physical harassment',
  'sos': 'SOS',
  'other': 'Other',
};

IconData evidenceIcon(String kind) => switch (kind) {
      'audio' => Icons.mic_none,
      'video' => Icons.videocam_outlined,
      'photo' => Icons.photo_outlined,
      'detail' => Icons.alternate_email,
      'report' => Icons.picture_as_pdf_outlined,
      _ => Icons.insert_drive_file_outlined,
    };

String evidenceLabel(String kind) => switch (kind) {
      'audio' => 'Audio recording',
      'video' => 'Video',
      'photo' => 'Photo',
      'detail' => 'Details',
      'report' => 'Report',
      _ => 'File',
    };

String sizeText(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

/// Where the user is now, for a new item ("Sector 62, Noida"); null if not allowed / not known.
/// Never waits long: the phone's last known position (instant), a fresh one only if there is
/// none (at most 4 s), and the place name at most 3 s. Saving evidence must not wait for GPS.
Future<({double lat, double lng, String? place})?> currentPlace() async {
  final cached = _lastPlace;
  if (cached != null && DateTime.now().difference(cached.$1) < const Duration(minutes: 2)) return cached.$2;
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return null;
    final pos = await Geolocator.getLastKnownPosition() ??
        await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(timeLimit: Duration(seconds: 4)));
    final area = await MapsService()
        .areaName(pos.latitude, pos.longitude)
        .timeout(const Duration(seconds: 3), onTimeout: () => null)
        .catchError((_) => null);
    final place = (lat: pos.latitude, lng: pos.longitude, place: area);
    _lastPlace = (DateTime.now(), place);
    return place;
  } catch (_) {
    return null;
  }
}

(DateTime, ({double lat, double lng, String? place}))? _lastPlace;

/// "Mere Saboot": the evidence vault (features 12–21). Opens with fingerprint, face or phone PIN
/// every time and locks again after 2 minutes away. Only the user can open what is inside.
class VaultScreen extends StatefulWidget {
  const VaultScreen({super.key});

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> with WidgetsBindingObserver {
  late final AppState _state = AppScope.read(context);
  VaultSession get _vault => _state.vault;
  String? _mode; // locked / setup / restore / open
  String? _error;
  bool _busy = false;
  List<EvidenceItem> _items = const [];
  List<Incident> _incidents = const [];
  List<PendingUpload> _pending = const [];
  VaultUsage? _usage;
  final Map<String, IncidentDetails> _incidentDetails = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vault.addListener(_onVault);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vault.removeListener(_onVault);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _vault.resumed();
  }

  void _onVault() {
    if (!mounted) return;
    if (!_vault.isOpen && _mode == 'open') {
      setState(() => _mode = 'locked');
    } else if (_vault.isOpen) {
      _load();
    }
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _mode = null;
    });
    try {
      final mode = await _vault.state();
      if (!mounted) return;
      setState(() => _mode = mode);
      if (mode == 'open') await _load();
      // 'locked': the unlock view asks for the password (or the fingerprint, if it is on).
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the vault. Please try again.');
    }
  }

  /// Locked with the Lock button (not by time away).
  bool _lockedByUser = false;

  Future<void> _opened() async {
    if (!mounted) return;
    _lockedByUser = false;
    setState(() => _mode = 'open');
    await _load();
  }

  bool _loading = false;
  bool _loadAgain = false;

  /// Reloads the lists; calls that arrive while loading are merged into one more load.
  Future<void> _load() async {
    if (_loading) {
      _loadAgain = true;
      return;
    }
    _loading = true;
    try {
      do {
        _loadAgain = false;
        await _loadOnce();
      } while (_loadAgain && mounted);
    } finally {
      _loading = false;
    }
  }

  /// Each part loads on its own (QA: "uploaded evidence is not displayed"): before, one failing part
  /// (a list, one incident title that would not unlock, the usage figure) hid everything, even the
  /// files still waiting on this phone. The real reason goes to the log.
  Future<void> _loadOnce() async {
    Object? problem; // only for what the user sees: the items, incidents and waiting files
    Future<T?> part<T>(String what, Future<T> Function() load, {bool shown = true}) async {
      try {
        return await load();
      } catch (e, st) {
        debugPrint('Mere Saboot: could not load $what: $e\n$st');
        if (shown) problem ??= e;
        return null;
      }
    }

    // All at the same time (one wait, not four).
    final results = await Future.wait<Object?>([
      part('items', _state.api.evidence),
      part('incidents', _state.api.incidents),
      part('usage', _state.api.vaultUsage, shown: false),
      part('files waiting on this phone', _vault.pending),
    ]);
    final items = results[0] as List<EvidenceItem>?;
    final incidents = results[1] as List<Incident>?;
    final usage = results[2] as VaultUsage?;
    final pending = results[3] as List<PendingUpload>?;
    for (final i in incidents ?? const <Incident>[]) {
      if (_incidentDetails.containsKey(i.id)) continue;
      try {
        _incidentDetails[i.id] = await _vault.incidentDetails(i);
      } catch (e) {
        // Its title cannot be read: still list it (and its items) with a plain title.
        debugPrint('Mere Saboot: could not unlock incident ${i.id}: $e');
        _incidentDetails[i.id] = IncidentDetails(title: 'Incident', date: i.createdAt);
      }
    }
    if (!mounted) return;
    final failed = problem;
    setState(() {
      if (items != null) _items = items;
      if (incidents != null) _incidents = incidents;
      if (usage != null) _usage = usage;
      if (pending != null) _pending = pending;
      _error = switch (failed) {
        null => null,
        ApiException(:final message) => message,
        _ => _vault.isOpen ? 'Could not load your evidence. Pull down to try again.' : null,
      };
    });
  }

  /// A file still on this phone: try the upload again, or view it from its encrypted copy.
  Future<void> _waitingItem(PendingUpload p) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Saved on this phone'),
        content: Text(_vault.uploadErrors[p.id] != null
            ? 'Your file is safe on this phone: ${_vault.uploadErrors[p.id]}'
            : 'This file is encrypted and kept on your phone until it reaches the server. You can still open it here.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'view'), child: const Text('Open')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'retry'), child: const Text('Try upload again')),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'view') {
      final item = await _vault.pendingItem(p.id);
      if (!mounted) return;
      if (item == null) {
        await _load();
        return;
      }
      await _open(EvidenceItemScreen(item: item, incidents: _incidents, incidentDetails: _incidentDetails));
      return;
    }
    await _vault.retryUploads();
    await _load();
    if (!mounted) return;
    final err = _vault.uploadErrors[p.id];
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err == null ? 'Uploaded.' : 'Saved on this phone: $err')));
  }

  Future<void> _open(Widget screen) async {
    _vault.touch();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted && _vault.isOpen) await _load();
  }

  Future<void> _addPicked({required String path, required String kind, String? name, String? mime}) async {
    final place = await currentPlace();
    if (!mounted) return;
    final note = await askNote(context, title: 'Add a note', hint: 'What does this show? (optional)');
    if (note == null || !mounted) return;
    final incidentId = await pickIncident(context, _incidents, _incidentDetails);
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      // The camera and the file picker leave an unencrypted copy in the app's cache: removed once
      // the encrypted one is made. A file outside the cache is the user's own and is never touched.
      final cache = (await getTemporaryDirectory()).path;
      await _vault.addFile(
        deleteSource: path.startsWith('$cache/'),
        path: path,
        kind: kind,
        details: ItemDetails(note: note, fileName: name, mime: mime, lat: place?.lat, lng: place?.lng, place: place?.place),
        incidentId: incidentId,
      );
      if (mounted) showInfo(context, 'Saved to Mere Saboot.');
    } on VaultProblem catch (e) {
      if (mounted) showInfo(context, e.message);
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  Future<void> _camera(bool video) async {
    _vault.touch();
    final free = await _state.engine.freeBytes().catchError((_) => 1 << 30);
    if (free < 200 * 1024 * 1024) {
      if (mounted) showInfo(context, 'Free up space to record.');
      return;
    }
    unawaited(currentPlace()); // looked up while the camera is open
    final picker = ImagePicker();
    final file = video
        ? await picker.pickVideo(source: ImageSource.camera, maxDuration: const Duration(minutes: 10))
        : await picker.pickImage(source: ImageSource.camera, imageQuality: 92);
    if (file == null || !mounted) return;
    await _addPicked(path: file.path, kind: video ? 'video' : 'photo', name: file.name, mime: video ? 'video/mp4' : 'image/jpeg');
  }

  Future<void> _files() async {
    _vault.touch();
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'heic', 'mp4', 'mov', '3gp', 'mkv', 'm4a', 'mp3', 'aac', 'wav', 'ogg', 'opus', 'amr', 'pdf'],
    );
    if (!mounted) return;
    for (final f in res) {
      if (f.path == null) continue;
      if ((await f.length() ?? 0) > 200 * 1024 * 1024) {
        if (!mounted) return;
        showInfo(context, 'This file is too large (max 200 MB).');
        continue;
      }
      await _addPicked(path: f.path!, kind: kindForName(f.name), name: f.name, mime: mimeForName(f.name));
      if (!mounted) return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final mode = _mode;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mere Saboot'),
        actions: [
          if (mode == 'open')
            IconButton(
              tooltip: 'Lock',
              icon: const Icon(Icons.lock_outline),
              // Stays on this page: it changes to the password screen (leaving the page at once
              // looked like a crash).
              onPressed: () {
                _lockedByUser = true;
                _vault.lock();
                showInfo(context, 'Mere Saboot is locked.');
              },
            ),
        ],
      ),
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: KeyedSubtree(
          key: ValueKey(mode),
          child: switch (mode) {
            null => _error != null ? _errorView() : const Center(child: CircularProgressIndicator()),
            'setup' => VaultSetupView(onDone: _start),
            'startOver' => VaultSetupView(startOver: true, onDone: _start),
            'locked' => VaultUnlockView(
                // Just locked with the button: do not pop the fingerprint prompt up again at once.
                autoFingerprint: !_lockedByUser,
                onOpened: _opened,
                onStartOver: () => setState(() => _mode = 'startOver'),
              ),
            _ => _openView(),
          },
        ),
      ),
    );
  }

  Widget _errorView() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.red)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _start, child: const Text('Try again')),
          ]),
        ),
      );

  String? _filter; // null = all, else photo / audio / video / file

  bool _kindMatches(String kind) => switch (_filter) {
        null => true,
        'file' => kind == 'file' || kind == 'report', // details (number, email) are not files: only under All
        final k => kind == k,
      };

  bool _matches(EvidenceItem i) => _kindMatches(i.kind);

  void _addEvidence() => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (ctx) => _AddEvidenceScreen(actions: [
            (Icons.mic_none, 'Record audio', 'Tap to start', () => _open(const AudioRecorderScreen())),
            (Icons.photo_camera_outlined, 'Take photo', 'Opens the camera', () => _camera(false)),
            (Icons.play_circle_outline, 'Record video', 'Opens the camera', () => _camera(true)),
            (Icons.description_outlined, 'Add files', 'Up to 200 MB', _files),
            (Icons.alternate_email, 'Add details', 'Number, email or profile', () => _open(AddDetailScreen(incidents: _incidents, incidentDetails: _incidentDetails))),
            (Icons.create_new_folder_outlined, 'New incident', 'Group items', () => _open(const IncidentFormScreen())),
          ]),
        ),
      );

  Widget _openView() {
    // A waiting item of an incident is shown inside that incident, not in the general list.
    final uploaded = _items.map((i) => i.id).toSet();
    final waiting = _pending.where((p) => !uploaded.contains(p.id)).toList();
    final looseWaiting = waiting.where((p) => !_incidents.any((i) => i.id == p.incidentId) && _kindMatches(p.kind)).toList();
    final shown = _items.where((i) => !i.hidden && _matches(i)).toList();
    final hidden = _items.where((i) => i.hidden).length;
    final usage = _usage;
    return Column(children: [
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            const Text('Only you can open these files.', style: TextStyle(fontSize: 17, color: AppColors.muted)),
            const SizedBox(height: 14),
            SizedBox(
              height: 48,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final (k, label) in const [(null, 'All'), ('photo', 'Photos'), ('audio', 'Audio'), ('video', 'Video'), ('file', 'Files')])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: PillChoice(label: label, selected: _filter == k, onSelected: (_) => setState(() => _filter = k)),
                  ),
              ]),
            ),
            const SizedBox(height: 10),
            if (_error != null) ...[
              NoticeBox(text: _error!, icon: Icons.error_outline, color: AppColors.red, background: AppColors.redSoft),
              const SizedBox(height: 14),
            ],
            if (_vault.uploadProblem != null) ...[
              NoticeBox(text: _vault.uploadProblem!, icon: Icons.cloud_off_outlined),
              const SizedBox(height: 14),
            ],
            if (_busy) const Padding(padding: EdgeInsets.only(bottom: 12), child: LinearProgressIndicator(color: AppColors.red)),
            if (looseWaiting.isNotEmpty) ...[
              const SectionLabel('Waiting to upload'),
              MenuGroup(children: [
                for (final p in looseWaiting)
                  MenuRow(
                    icon: evidenceIcon(p.kind),
                    title: evidenceLabel(p.kind),
                    subtitle: _vault.isUploading(p.id)
                        ? 'Saved on this phone · uploading…'
                        : _vault.uploadErrors[p.id] != null
                            ? 'Saved on this phone · ${_vault.uploadErrors[p.id]}'
                            : 'Saved on this phone · uploads when online',
                    trailing: _vault.isUploading(p.id)
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.cloud_upload_outlined, color: AppColors.muted),
                    onTap: () => _waitingItem(p),
                  ),
              ]),
              const SizedBox(height: 14),
            ],
            if (shown.isEmpty && looseWaiting.isEmpty)
              AppCard(
                child: EmptyState(
                  key: const Key('vault-empty'),
                  icon: Icons.lock_outline,
                  text: _filter != null
                      ? switch (_filter) {
                          'photo' => 'No photos yet.',
                          'audio' => 'No audio yet.',
                          'video' => 'No videos yet.',
                          _ => 'No files yet.',
                        }
                      : '$vaultTagline. Record, photograph or add files. Only you can open them.',
                ),
              )
            else
              MenuGroup(children: [
                for (final i in shown) EvidenceRow(item: i, onTap: () => _open(EvidenceItemScreen(item: i, incidents: _incidents, incidentDetails: _incidentDetails))),
              ]),
            const SizedBox(height: 14),
            MenuGroup(children: [
              MenuRow(
                icon: Icons.description_outlined,
                title: 'Incidents',
                subtitle: _incidents.isEmpty ? 'Group items and make a report' : '${_incidents.length} incident${_incidents.length == 1 ? '' : 's'}. Group items and make a report',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (ctx) => _IncidentsListScreen(
                      incidents: _incidents,
                      details: _incidentDetails,
                      waitingIn: (id) => waiting.where((p) => p.incidentId == id).length,
                      onOpen: (i) => _open(IncidentScreen(incident: i, details: _incidentDetails[i.id]!, all: _items, incidents: _incidents, incidentDetails: _incidentDetails)),
                      onNew: () => _open(const IncidentFormScreen()),
                    ),
                  ),
                ),
              ),
              if (hidden > 0)
                MenuRow(
                  icon: Icons.visibility_outlined,
                  title: 'Hidden items',
                  subtitle: '$hidden item${hidden == 1 ? '' : 's'}',
                  onTap: () => _open(HiddenItemsScreen(items: _items.where((i) => i.hidden).toList(), incidents: _incidents, incidentDetails: _incidentDetails)),
                ),
              MenuRow(icon: Icons.history, title: 'Access history', subtitle: 'Every view, export and share', onTap: () => _open(const AccessHistoryScreen())),
              MenuRow(icon: Icons.key_outlined, title: 'Password', subtitle: 'Change it, or open with fingerprint', onTap: () => _open(const VaultPasswordScreen())),
            ]),
            if (usage != null) ...[
              const SizedBox(height: 14),
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Text('Storage', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(width: 12),
                    Expanded(child: Text('${sizeText(usage.usedBytes)} of ${sizeText(usage.limitBytes)}', textAlign: TextAlign.end, style: const TextStyle(color: AppColors.muted))),
                  ]),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: usage.limitBytes == 0 ? 0 : (usage.usedBytes / usage.limitBytes).clamp(0, 1),
                      minHeight: 6,
                      backgroundColor: const Color(0xFFF0ECE7),
                      color: AppColors.red,
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: FilledButton.icon(
          key: const Key('add-evidence'),
          onPressed: _busy ? null : _addEvidence,
          icon: const Icon(Icons.add),
          label: const Text('Add evidence'),
        ),
      ),
    ]);
  }
}

/// Add evidence (design 69): the ways to put something into Mere Saboot.
class _AddEvidenceScreen extends StatelessWidget {
  const _AddEvidenceScreen({required this.actions});
  final List<(IconData, String, String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Add evidence')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.0,
            children: [
              for (final (icon, title, sub, cb) in actions)
                AppCard(
                  onTap: () {
                    Navigator.pop(context);
                    cb();
                  },
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    IconTile(icon, size: 46),
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      Text(sub, style: const TextStyle(fontSize: 14, color: AppColors.muted)),
                    ]),
                  ]),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const NoticeBox(text: 'Everything is encrypted on this phone. Title and note too.', icon: Icons.lock_outline, color: AppColors.green, background: AppColors.greenSoft),
        ]),
      );
}

/// Incidents (design 71): groups of items you can turn into one report.
class _IncidentsListScreen extends StatelessWidget {
  const _IncidentsListScreen({required this.incidents, required this.details, required this.waitingIn, required this.onOpen, required this.onNew});
  final List<Incident> incidents;
  final Map<String, IncidentDetails> details;
  final int Function(String incidentId) waitingIn;
  final void Function(Incident) onOpen;
  final VoidCallback onNew;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Incidents')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('Group items together to make one report.', style: TextStyle(fontSize: 17, color: AppColors.muted)),
              const SizedBox(height: 14),
              if (incidents.isEmpty)
                const AppCard(child: EmptyState(icon: Icons.folder_open_outlined, text: 'No incidents yet. Group items into an incident to make a report.'))
              else
                MenuGroup(children: [
                  for (final i in incidents)
                    MenuRow(
                      icon: Icons.description_outlined,
                      title: details[i.id]?.title ?? 'Incident',
                      subtitle: incidentSubtitle(i, waitingIn(i.id)),
                      onTap: () {
                        Navigator.pop(context);
                        onOpen(i);
                      },
                    ),
                ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: FilledButton.icon(
              key: const Key('new-incident'),
              onPressed: () {
                Navigator.pop(context);
                onNew();
              },
              icon: const Icon(Icons.add),
              label: const Text('New incident'),
            ),
          ),
        ]),
      );
}

/// The vault's header: the lock tile and what the vault is (setup and unlock screens).
class VaultHero extends StatelessWidget {
  const VaultHero({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Center(
        child: Container(
          width: compact ? 72 : 104,
          height: compact ? 72 : 104,
          decoration: BoxDecoration(color: AppColors.redSoft, borderRadius: BorderRadius.circular(28)),
          child: Icon(Icons.lock_outline, size: compact ? 32 : 48, color: AppColors.red),
        ),
      );
}

String kindForName(String name) {
  final ext = name.toLowerCase().split('.').last;
  if (const {'jpg', 'jpeg', 'png', 'webp', 'heic'}.contains(ext)) return 'photo';
  if (const {'mp4', 'mov', '3gp', 'mkv'}.contains(ext)) return 'video';
  if (const {'m4a', 'mp3', 'aac', 'wav', 'ogg', 'opus', 'amr'}.contains(ext)) return 'audio';
  return 'file';
}

String mimeForName(String name) {
  final ext = name.toLowerCase().split('.').last;
  return switch (ext) {
    'jpg' || 'jpeg' => 'image/jpeg',
    'png' => 'image/png',
    'webp' => 'image/webp',
    'heic' => 'image/heic',
    'mp4' => 'video/mp4',
    'mov' => 'video/quicktime',
    '3gp' => 'video/3gpp',
    'mkv' => 'video/x-matroska',
    'm4a' || 'aac' => 'audio/mp4',
    'mp3' => 'audio/mpeg',
    'wav' => 'audio/wav',
    'ogg' || 'opus' => 'audio/ogg',
    'amr' => 'audio/amr',
    'pdf' => 'application/pdf',
    _ => 'application/octet-stream',
  };
}

/// A short note (null = cancelled).
Future<String?> askNote(BuildContext context, {required String title, String hint = '', String initial = ''}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, maxLines: 4, minLines: 2, maxLength: 2000, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.pop(ctx, c.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

/// Picks an incident for a new item (null = none).
Future<String?> pickIncident(BuildContext context, List<Incident> incidents, Map<String, IncidentDetails> details) async {
  if (incidents.isEmpty) return null;
  return showModalBottomSheet<String?>(
    context: context,
    backgroundColor: AppColors.cream,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
        const Text('Add to an incident?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            MenuRow(icon: Icons.inbox_outlined, title: 'No incident', onTap: () => Navigator.pop(ctx)),
            for (final i in incidents)
              MenuRow(
                icon: Icons.folder_outlined,
                accent: true,
                title: details[i.id]?.title ?? 'Incident',
                subtitle: incidentKinds[i.kind],
                onTap: () => Navigator.pop(ctx, i.id),
              ),
          ]),
        ),
      ]),
    ),
  );
}
