import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../../api/api_client.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';

const bloodGroups = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];

const genders = [('female', 'Female'), ('male', 'Male'), ('other', 'Other')];

/// Name, photo, blood group (first setup and Settings → Profile). From Settings also the optional
/// details only the user sees: gender, date of birth, email, home address and medical notes.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.fromSettings = false});
  final bool fromSettings;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final TextEditingController _name;
  late final TextEditingController _email;
  late final TextEditingController _address;
  late final TextEditingController _medical;
  String? _blood;
  String? _gender;
  DateTime? _birth;
  String? _error;

  @override
  void initState() {
    super.initState();
    final me = AppScope.read(context).me!;
    _name = TextEditingController(text: me.name ?? '');
    _email = TextEditingController(text: me.email ?? '');
    _address = TextEditingController(text: me.homeAddress ?? '');
    _medical = TextEditingController(text: me.medicalNotes ?? '');
    _blood = me.bloodGroup;
    _gender = me.gender;
    _birth = me.dateOfBirth == null ? null : DateTime.tryParse(me.dateOfBirth!);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _address.dispose();
    _medical.dispose();
    super.dispose();
  }

  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birth ?? DateTime(now.year - 25, now.month, now.day),
      firstDate: DateTime(now.year - 120),
      lastDate: now,
      helpText: 'Date of birth',
    );
    if (picked != null) setState(() => _birth = picked);
  }

  /// The optional details (Settings only); empty = cleared.
  Map<String, String?> _details() {
    String? text(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    return {
      'gender': _gender,
      'dateOfBirth': _birth == null ? null : DateFormat('yyyy-MM-dd').format(_birth!),
      'email': text(_email),
      'homeAddress': text(_address),
      'medicalNotes': text(_medical),
    };
  }

  /// Same rule as the server: 2–50 characters, letters in any language, spaces and . ' ’ -.
  static String? checkName(String v) {
    final name = v.trim();
    if (name.length < 2) return 'Enter your name (at least 2 characters)';
    if (name.length > 50) return 'Name can be at most 50 characters';
    if (!RegExp(r"^[\p{L}\p{M}][\p{L}\p{M} .'’-]*$", unicode: true).hasMatch(name)) {
      return "Use letters, spaces and . ' - only";
    }
    return null;
  }

  Future<void> _save() async {
    final problem = checkName(_name.text);
    if (problem != null) return setState(() => _error = problem);
    final email = _email.text.trim();
    if (widget.fromSettings && email.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      return setState(() => _error = 'Enter a valid email address.');
    }
    final state = AppScope.read(context);
    try {
      final me = await state.api.updateProfile(
        name: _name.text.trim(),
        bloodGroup: _blood,
        clearBloodGroup: _blood == null,
        details: widget.fromSettings ? _details() : const {},
      );
      await state.profileSaved(me);
      if (widget.fromSettings && mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  bool _photoBusy = false;

  /// Camera or gallery; null when closed without choosing.
  Future<ImageSource?> _askPhotoSource() => showModalBottomSheet<ImageSource>(
        context: context,
        builder: (c) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              MenuRow(icon: Icons.photo_camera_outlined, title: 'Take a photo', onTap: () => Navigator.pop(c, ImageSource.camera)),
              MenuRow(icon: Icons.photo_library_outlined, title: 'Choose from gallery', onTap: () => Navigator.pop(c, ImageSource.gallery)),
            ]),
          ),
        ),
      );

  Future<void> _pickPhoto() async {
    if (_photoBusy) return;
    final state = AppScope.read(context);
    final source = await _askPhotoSource();
    if (source == null) return;
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: source,
        preferredCameraDevice: CameraDevice.front,
        maxWidth: 800,
        imageQuality: 80,
      );
    } catch (_) {
      if (mounted) {
        showInfo(
          context,
          source == ImageSource.camera
              ? 'Could not open the camera. Allow the camera for Sarthi Rakshak in your phone settings.'
              : 'Could not open your photos. Allow photo access for Sarthi Rakshak.',
        );
      }
      return;
    }
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (bytes.length > 2 * 1024 * 1024) {
      if (mounted) showInfo(context, 'The photo must be at most 2 MB. Choose a smaller one.');
      return;
    }
    setState(() => _photoBusy = true);
    // Shown at once and kept on this phone.
    await state.setLocalPhoto(bytes);
    try {
      final link = await state.api.photoUploadLink(bytes.length);
      await state.api.upload(link, bytes);
      await state.profileSaved(await state.api.savePhoto(link.key));
      if (mounted) showInfo(context, 'Photo updated.');
    } on ApiException catch (e) {
      if (mounted) {
        showInfo(context, e.isOffline || e.code == 'upload_failed' || e.status >= 500
            ? 'Photo saved on this phone. It could not be uploaded to your account right now.'
            : e.message);
      }
    } catch (_) {
      // The file storage could not be reached (e.g. a test server without it).
      if (mounted) showInfo(context, 'Photo saved on this phone. It could not be uploaded to your account right now.');
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).me!;
    return Scaffold(
      appBar: AppBar(title: Text(widget.fromSettings ? 'My profile' : 'Your profile')),
      body: Column(children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: [
              if (!widget.fromSettings)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text('Your guardians see your first name in alerts. Blood group helps in an emergency.',
                      style: TextStyle(color: AppColors.muted, fontSize: 17, height: 1.4)),
                ),
              Center(
                child: GestureDetector(
                  key: const Key('profile-photo'),
                  onTap: _pickPhoto,
                  child: Stack(children: [
                    ProfileAvatar(name: me.name ?? '', photoUrl: me.photoUrl, localPhoto: AppScope.of(context).localPhoto, size: 108),
                    if (_photoBusy) const Positioned.fill(child: Center(child: CircularProgressIndicator())),
                  ]),
                ),
              ),
              Center(
                child: TextButton(
                  key: const Key('change-photo'),
                  onPressed: _pickPhoto,
                  child: const Text('Change photo', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w800, fontSize: 17)),
                ),
              ),
              const FormLabel('Full name'),
              TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(hintText: 'Full name')),
              const Padding(padding: EdgeInsets.only(top: 6), child: Text('Guardians see your first name in alerts.', style: TextStyle(color: AppColors.muted, fontSize: 14))),
              const FormLabel('Mobile number'),
              // Read-only: the number is the login, it cannot be changed here.
              InputDecorator(
                decoration: const InputDecoration(suffixIcon: Icon(Icons.lock_outline, size: 18, color: AppColors.muted), fillColor: Color(0xFFF3F0EC)),
                child: Text(prettyPhone(me.phone), style: const TextStyle(fontSize: 16, color: AppColors.ink)),
              ),
              const FormLabel('Blood group (optional)'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final g in bloodGroups)
                  PillChoice(key: Key('blood-$g'), label: g, selected: _blood == g, onSelected: (_) => setState(() => _blood = _blood == g ? null : g)),
              ]),
              if (widget.fromSettings) ...[
                const SizedBox(height: 22),
                const Text('More about you', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                const Text('Only you see these details. Guardians do not.', style: TextStyle(color: AppColors.muted, fontSize: 16)),
                const FormLabel('Gender'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (value, label) in genders)
                    PillChoice(
                      key: Key('gender-$value'),
                      label: label,
                      selected: _gender == value,
                      // Tapping the chosen one again clears it.
                      onSelected: (_) => setState(() => _gender = _gender == value ? null : value),
                    ),
                ]),
                const FormLabel('Date of birth'),
                InkWell(
                  key: const Key('birth'),
                  borderRadius: BorderRadius.circular(20),
                  onTap: _pickBirth,
                  child: InputDecorator(
                    decoration: InputDecoration(
                      suffixIcon: _birth == null
                          ? const Icon(Icons.calendar_month_outlined, color: AppColors.muted)
                          : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _birth = null)),
                    ),
                    child: Text(
                      _birth == null ? 'DD MM YYYY' : DateFormat('d MMMM y').format(_birth!),
                      style: TextStyle(fontSize: 16, color: _birth == null ? AppColors.muted : AppColors.ink),
                    ),
                  ),
                ),
                const FormLabel('Email'),
                TextField(key: const Key('email'), controller: _email, keyboardType: TextInputType.emailAddress, autocorrect: false, decoration: const InputDecoration(hintText: 'Enter your email')),
                const FormLabel('Home address'),
                TextField(
                  key: const Key('address'),
                  controller: _address,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'House, street, area, city', counterText: ''),
                ),
                const FormLabel('Medical notes'),
                TextField(
                  key: const Key('medical'),
                  controller: _medical,
                  maxLines: 4,
                  minLines: 3,
                  maxLength: 500,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'Allergies, conditions or medicines', counterText: ''),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w500)),
              ],
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: BusyButton(label: widget.fromSettings ? 'Save' : 'Continue', onPressed: _save)),
      ]),
    );
  }
}

/// The name rule, also used by the Sign up page.
String? checkProfileName(String v) => _ProfileScreenState.checkName(v);

/// Exposes the name rule to tests.
class ProfileScreenTestHook {
  static String? check(String v) => _ProfileScreenState.checkName(v);
}
