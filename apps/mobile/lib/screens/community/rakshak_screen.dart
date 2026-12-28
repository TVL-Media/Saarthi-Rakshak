import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/phase2_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import 'community_screen.dart' show pickArea;

const idTypes = {
  'aadhaar': 'Aadhaar',
  'pan': 'PAN card',
  'driving_licence': 'Driving licence',
  'voter_id': 'Voter ID',
  'passport': 'Passport',
};

/// Become a Rakshak (feature 23): apply as a verified volunteer for your area.
class RakshakScreen extends StatefulWidget {
  const RakshakScreen({super.key});

  @override
  State<RakshakScreen> createState() => _RakshakScreenState();
}

class _RakshakScreenState extends State<RakshakScreen> {
  late final AppState _state = AppScope.read(context);
  late Future<RakshakApplication?> _future = _state.api.rakshakApplication();

  void _reload() => setState(() {
        _future = _state.api.rakshakApplication();
      });

  Future<void> _withdraw() async {
    if (!await confirm(context, 'Withdraw your application?', 'Your documents will be deleted.', yes: 'Withdraw', danger: true)) return;
    try {
      await _state.api.rakshakWithdraw();
      _reload();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Become a Rakshak')),
        body: FutureBuilder<RakshakApplication?>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) {
              return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Could not load. Please try again.'),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                ]),
              );
            }
            final app = snap.data;
            if (app == null || app.status == 'withdrawn' || app.status == 'rejected') {
              return _Intro(previous: app, onApply: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const RakshakFormScreen()));
                _reload();
              });
            }
            final approved = app.status == 'approved';
            final text = approved
                ? 'You are a verified Rakshak for ${app.areas.join(', ')}. Thank you for keeping people safe.'
                : 'We are checking your documents. This usually takes a few days. We will notify you.';
            return Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
                  const SizedBox(height: 48),
                  Center(
                    child: Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(color: approved ? AppColors.greenSoft : AppColors.redSoft, borderRadius: BorderRadius.circular(28)),
                      child: Icon(approved ? Icons.verified_outlined : Icons.schedule, size: 48, color: approved ? AppColors.green : AppColors.red),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(approved ? 'Approved' : 'Under review',
                      textAlign: TextAlign.center, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, color: AppColors.muted, height: 1.4)),
                  const SizedBox(height: 4),
                  Text('Applied ${dateTime(app.createdAt)}', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                  const SizedBox(height: 40),
                  const SectionLabel('Once you are approved'),
                  // Approved Rakshaks can be seen in "Rakshaks Near Me" while they switch this on.
                  if (approved && _state.feature3('nearby'))
                    const AvailableNowCard()
                  else
                    const AppCard(
                      padding: EdgeInsets.fromLTRB(14, 12, 10, 12),
                      child: Row(children: [
                        IconTile(Icons.shield_outlined, size: 46),
                        SizedBox(width: 14),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('Available now', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                            SizedBox(height: 2),
                            Text('People nearby see your first name only', style: TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.3)),
                          ]),
                        ),
                        Switch(value: false, onChanged: null),
                      ]),
                    ),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  FilledButton(onPressed: () => Navigator.maybePop(context), child: const Text('Back to home')),
                  if (app.status == 'under_review')
                    TextButton(
                      onPressed: _withdraw,
                      child: const Text('Withdraw application', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)),
                    ),
                ]),
              ),
            ]);
          },
        ),
      );
}

/// "Available now" for an approved Rakshak: while on, the phone shares its position every few
/// minutes so people nearby see a Rakshak is close (first name and a rounded position only). It
/// turns itself off after the hours set by the admins. Asks for consent the first time.
class AvailableNowCard extends StatefulWidget {
  const AvailableNowCard({super.key});

  @override
  State<AvailableNowCard> createState() => _AvailableNowCardState();
}

class _AvailableNowCardState extends State<AvailableNowCard> {
  late final AppState _state = AppScope.read(context);
  static const _consentKey = 'rakshak_available_consent';
  bool _busy = false;

  int get _hours => ((_state.me?.rules['rakshak.available_hours'] ?? 4).round()).clamp(1, 12);

  @override
  void initState() {
    super.initState();
    _state.rakshakAvailable.addListener(_onChange);
    // The phone may have been sharing since before this screen opened (or stopped meanwhile).
    _state.engine.rakshakAvailableUntil().then((until) {
      if (mounted) _state.rakshakAvailable.value = (until: until, reason: _state.rakshakAvailable.value.reason);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _state.rakshakAvailable.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    final v = _state.rakshakAvailable.value;
    if (v.until != null) return;
    final why = switch (v.reason) {
      'time_up' => 'Available now ended after $_hours hours. Switch it on again if you are still free.',
      'refused' => 'Available now was stopped by the server (approval or time limit). Switch it on again later.',
      'unavailable' => 'Rakshaks Near Me is switched off for now.',
      'no_location' => 'Allow location for Sarthi Rakshak to be available.',
      _ => null,
    };
    if (why != null) showInfo(context, why);
  }

  Future<bool> _consent() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_consentKey) == true) return true;
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Be available as a Rakshak?'),
        content: Text(
          'While this is on, your phone shares your approximate location every few minutes so people near you can '
          'see that a Rakshak is close.\n\n'
          '• Only your first name is shown, never your phone number.\n'
          '• Your position is rounded and no history of it is kept.\n'
          '• It turns off by itself after $_hours hours, and you can stop it any time.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('I agree')),
        ],
      ),
    );
    if (ok == true) await prefs.setBool(_consentKey, true);
    return ok == true;
  }

  Future<void> _set(bool on) async {
    setState(() => _busy = true);
    try {
      if (on) {
        if (!await _consent()) return;
        var p = await Geolocator.checkPermission();
        if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
        if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
          if (mounted) showInfo(context, 'Allow location for Sarthi Rakshak to be available.');
          return;
        }
        await _state.engine.rakshakAvailableStart(_hours);
        final until = await _state.engine.rakshakAvailableUntil();
        _state.rakshakAvailable.value = (until: until, reason: null);
      } else {
        await _state.engine.rakshakAvailableStop();
        _state.rakshakAvailable.value = (until: null, reason: 'off');
      }
    } catch (_) {
      if (mounted) showInfo(context, 'Could not change Available now. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final until = _state.rakshakAvailable.value.until;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(children: [
        IconTile(Icons.shield_outlined, size: 46, color: until != null ? AppColors.green : AppColors.red, background: until != null ? AppColors.greenSoft : AppColors.redSoft),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Available now', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(
              until != null
                  ? 'People nearby can see a Rakshak is close. On until ${DateFormat('h:mm a').format(until)}.'
                  : 'People nearby see your first name only',
              style: const TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.3),
            ),
          ]),
        ),
        Switch(key: const Key('rakshak-available'), value: until != null, onChanged: _busy ? null : _set),
      ]),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.previous, required this.onApply});
  final RakshakApplication? previous;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            const Text('Help keep your area safe as a verified volunteer.', style: TextStyle(fontSize: 18, color: AppColors.muted, height: 1.4)),
            const SizedBox(height: 18),
            if (previous?.status == 'rejected')
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: NoticeBox(
                  text: 'Your last application was not approved${previous!.reason == null ? '' : ': ${previous!.reason}'}. You can apply again.',
                  icon: Icons.info_outline,
                ),
              ),
            const SectionLabel('You can apply if you'),
            MenuGroup(children: const [
              _Who(Icons.person_outline, 'Are 18 or older'),
              _Who(Icons.place_outlined, 'Live or work in Noida'),
              _Who(Icons.description_outlined, 'Have a government ID'),
              _Who(Icons.check, 'Agree to background checks'),
            ]),
            const SizedBox(height: 16),
            const NoticeBox(
              text: 'We keep only the last 4 digits of your ID number. Your documents are seen only by our verification team and deleted if you withdraw.',
              icon: Icons.lock_outline,
              color: AppColors.green,
              background: AppColors.greenSoft,
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: FilledButton(key: const Key('rakshak-apply'), onPressed: onApply, child: const Text('Start application')),
        ),
      ]);
}

class _Who extends StatelessWidget {
  const _Who(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        child: Row(children: [
          IconTile(icon, size: 46),
          const SizedBox(width: 14),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
        ]),
      );
}

class RakshakFormScreen extends StatefulWidget {
  const RakshakFormScreen({super.key});

  @override
  State<RakshakFormScreen> createState() => _RakshakFormScreenState();
}

class _RakshakFormScreenState extends State<RakshakFormScreen> {
  late final AppState _state = AppScope.read(context);
  late final _name = TextEditingController(text: _state.me?.name ?? '');
  late final _address = TextEditingController(text: _state.me?.homeAddress ?? '');
  final _last4 = TextEditingController();
  final _why = TextEditingController();
  late DateTime? _dob = DateTime.tryParse(_state.me?.dateOfBirth ?? '');
  /// Areas where this Rakshak can help: 1 to [maxRakshakAreas], no repeats (the first is the main one).
  final List<String> _chosenAreas = [];
  String _idType = 'aadhaar';
  final Map<String, XFile> _docs = {};
  bool _agree = false;
  String? _error;
  List<String> _areas = const [];

  @override
  void initState() {
    super.initState();
    _state.api.communityAreas().then((a) {
      if (mounted) setState(() => _areas = a);
    }).catchError((_) {});
  }

  Future<void> _addArea() async {
    final a = (await pickArea(context, _areas))?.trim();
    if (a == null || a.isEmpty || !mounted) return;
    if (_chosenAreas.any((x) => x.toLowerCase() == a.toLowerCase())) {
      showInfo(context, '$a is already added.');
      return;
    }
    setState(() {
      _chosenAreas.add(a);
      _error = null;
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    _last4.dispose();
    _why.dispose();
    super.dispose();
  }

  bool get _adult {
    final d = _dob;
    if (d == null) return false;
    final now = DateTime.now();
    final eighteen = DateTime(d.year + 18, d.month, d.day);
    return !eighteen.isAfter(now);
  }

  Future<void> _pick(String doc) async {
    final f = await ImagePicker().pickImage(
      source: ImageSource.camera,
      preferredCameraDevice: doc == 'selfie' ? CameraDevice.front : CameraDevice.rear,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 80,
    );
    if (f != null) setState(() => _docs[doc] = f);
  }

  Future<void> _submit() async {
    String? problem;
    if (_name.text.trim().length < 2) problem = 'Enter your full name.';
    if (problem == null && !_adult) problem = 'You must be 18 or older.';
    if (problem == null && _address.text.trim().length < 10) problem = 'Enter your full address.';
    if (problem == null && _chosenAreas.isEmpty) problem = 'Choose at least one area.';
    if (problem == null && !RegExp(r'^[0-9A-Za-z]{4}$').hasMatch(_last4.text.trim())) problem = 'Enter the last 4 characters of your ID number.';
    if (problem == null && _why.text.trim().length < 20) problem = 'Tell us a little more about why you want to help (at least 20 characters).';
    if (problem == null && _docs.length < 3) problem = 'Add both sides of your ID and a selfie.';
    if (problem == null && !_agree) problem = 'Please agree to the verification checks.';
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _error = null);
    try {
      final keys = <String, String>{};
      var n = 0;
      for (final e in _docs.entries) {
        n++;
        if (mounted) setState(() => _progress = 'Uploading photo $n of ${_docs.length}…');
        final size = await File(e.value.path).length();
        final link = await _state.api.rakshakDocLink(e.key, size);
        await _state.api.uploadFile(link, e.value.path);
        keys[e.key] = link.key;
      }
      if (mounted) setState(() => _progress = 'Sending your application…');
      await _state.api.rakshakApply({
        'fullName': _name.text.trim(),
        'dateOfBirth': DateFormat('yyyy-MM-dd').format(_dob!),
        'address': _address.text.trim(),
        'area': _chosenAreas.first,
        'areas': _chosenAreas,
        'idType': _idType,
        'idLast4': _last4.text.trim().toUpperCase(),
        'motivation': _why.text.trim(),
        'documents': keys,
        'agreeToChecks': true,
      });
      if (mounted) {
        showInfo(context, 'Application sent. We will notify you.');
        Navigator.pop(context);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = 'Your application was not sent. ${e.message}');
    } catch (_) {
      // Any other failure (e.g. a photo that cannot be read): never fail silently.
      if (mounted) setState(() => _error = 'Your application was not sent. Please try again.');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  /// What is happening while sending (photos first, then the form).
  String? _progress;

  int _step = 0;

  /// Step 1 checks (name, birth date, address, areas, reason). Step 2 is checked by [_submit].
  void _next() {
    String? problem;
    if (_name.text.trim().length < 2) problem = 'Enter your full name.';
    if (problem == null && !_adult) problem = 'You must be 18 or older.';
    if (problem == null && _address.text.trim().length < 10) problem = 'Enter your full address.';
    if (problem == null && _chosenAreas.isEmpty) problem = 'Choose at least one area.';
    if (problem == null && _why.text.trim().length < 20) problem = 'Tell us a little more about why you want to help (at least 20 characters).';
    setState(() {
      _error = problem;
      if (problem == null) _step = 1;
    });
  }

  Widget _docRow(String key, String label, String? sub, IconData icon) {
    final f = _docs[key];
    return InkWell(
      onTap: () => _pick(key),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        child: Row(children: [
          f == null
              ? IconTile(icon, size: 46)
              : ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.file(File(f.path), width: 46, height: 46, fit: BoxFit.cover)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              if (f != null)
                const Text('Added', style: TextStyle(fontSize: 14.5, color: AppColors.green))
              else if (sub != null)
                Text(sub, style: const TextStyle(fontSize: 14.5, color: AppColors.muted)),
            ]),
          ),
          const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
        ]),
      ),
    );
  }

  Widget _step1() => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
        const Text('Step 1 of 2', style: TextStyle(fontSize: 14, color: AppColors.muted)),
        const FormLabel('Full name'),
        TextField(controller: _name, maxLength: 80, decoration: const InputDecoration(hintText: 'As on your ID', counterText: '')),
        const FormLabel('Date of birth'),
        InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () async {
            final now = DateTime.now();
            final d = await showDatePicker(
              context: context,
              initialDate: _dob ?? DateTime(now.year - 25),
              firstDate: DateTime(1920),
              lastDate: now,
            );
            if (d != null) setState(() => _dob = d);
          },
          child: InputDecorator(
            decoration: const InputDecoration(),
            child: Text(_dob == null ? 'DD MM YYYY' : DateFormat('dd MM yyyy').format(_dob!),
                style: TextStyle(fontSize: 16, color: _dob == null ? AppColors.muted : AppColors.ink)),
          ),
        ),
        const FormLabel('Home address'),
        TextField(controller: _address, maxLength: 300, decoration: const InputDecoration(hintText: 'House, street, area, city', counterText: '')),
        const FormLabel('Areas you will help in'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in _chosenAreas)
            InputChip(
              key: ValueKey('area-$a'),
              label: Text(a, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              backgroundColor: AppColors.navy,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              deleteIconColor: Colors.white,
              onDeleted: () => setState(() => _chosenAreas.remove(a)),
              deleteButtonTooltipMessage: 'Remove $a',
            ),
          if (_chosenAreas.length < maxRakshakAreas)
            ActionChip(
              key: const Key('add-area'),
              label: const Text('Add area', style: TextStyle(fontWeight: FontWeight.w600)),
              backgroundColor: Colors.white,
              side: BorderSide.none,
              shape: const StadiumBorder(),
              onPressed: _addArea,
            ),
        ]),
        const FormLabel('Why do you want to help?'),
        TextField(controller: _why, minLines: 4, maxLines: 6, maxLength: 1000, decoration: const InputDecoration(hintText: 'Tell us in at least 20 characters', counterText: '')),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const Key('rakshak-error'), style: const TextStyle(color: AppColors.red))),
      ]);

  Widget _step2() => ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
        const Text('Step 2 of 2', style: TextStyle(fontSize: 14, color: AppColors.muted)),
        const FormLabel('ID type'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in idTypes.entries) PillChoice(label: e.value, selected: _idType == e.key, onSelected: (_) => setState(() => _idType = e.key)),
        ]),
        const FormLabel('Last 4 characters of your ID'),
        TextField(
          controller: _last4,
          maxLength: 4,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9A-Za-z]'))],
          decoration: const InputDecoration(hintText: 'For example, 4821', counterText: ''),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 6),
          child: Text('Never enter the full number.', style: TextStyle(color: AppColors.muted, fontSize: 14)),
        ),
        const SizedBox(height: 14),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            _docRow('idFront', 'ID front', 'Cover the middle digits of Aadhaar', Icons.photo_camera_outlined),
            const Divider(height: 1, indent: 76, color: AppColors.line),
            _docRow('idBack', 'ID back', null, Icons.photo_camera_outlined),
            const Divider(height: 1, indent: 76, color: AppColors.line),
            _docRow('selfie', 'Selfie', null, Icons.person_outline),
          ]),
        ),
        const SizedBox(height: 10),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _agree,
          onChanged: (v) => setState(() => _agree = v ?? false),
          title: const Text('I agree to identity and background checks. My details are true.', style: TextStyle(fontSize: 15)),
        ),
        if (_error != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, key: const Key('rakshak-error'), style: const TextStyle(color: AppColors.red))),
        if (_progress != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_progress!, key: const Key('rakshak-progress'), textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
          ),
      ]);

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _step == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _step = 0);
        },
        child: Scaffold(
          appBar: AppBar(title: Text(_step == 0 ? 'Your details' : 'Your ID')),
          body: Column(children: [
            Expanded(child: _step == 0 ? _step1() : _step2()),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: _step == 0
                  ? FilledButton(key: const Key('rakshak-next'), onPressed: _next, child: const Text('Next'))
                  : BusyButton(label: 'Send application', onPressed: _submit),
            ),
          ]),
        ),
      );
}
