import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../api/phase2_api.dart';
import '../../state/app_state.dart';
import '../../state/vault_session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'vault_screen.dart';

/// A password box with a show / hide eye.
class PasswordField extends StatefulWidget {
  const PasswordField({super.key, required this.controller, required this.label, this.onSubmitted, this.autofocus = false, this.hint});
  final String? hint;
  final TextEditingController controller;
  final String label;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool _show = false;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FormLabel(widget.label),
        TextField(
          controller: widget.controller,
          obscureText: !_show,
          autocorrect: false,
          enableSuggestions: false,
          autofocus: widget.autofocus,
          onSubmitted: widget.onSubmitted,
          decoration: InputDecoration(
            hintText: widget.hint ?? 'Enter your password',
            suffixIcon: IconButton(
              tooltip: _show ? 'Hide password' : 'Show password',
              icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
              onPressed: () => setState(() => _show = !_show),
            ),
          ),
        ),
      ]);
}

/// Asks for the Mere Saboot password (e.g. before sharing evidence). Null if cancelled.
Future<String?> askVaultPassword(BuildContext context, {String title = 'Enter your Mere Saboot password'}) =>
    showDialog<String>(context: context, builder: (_) => _PasswordDialog(title: title));

// The dialogs own their text fields: they are thrown away only when the dialog has fully closed
// (disposing them as soon as the dialog returned broke its closing animation).

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.title});
  final String title;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: PasswordField(controller: _c, label: 'Password', autofocus: true, onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _c.text), child: const Text('OK')),
        ],
      );
}

/// "Reset Mere Saboot?" with evidence in it: the user must type RESET (any case).
class _ResetConfirmDialog extends StatefulWidget {
  const _ResetConfirmDialog({required this.items});
  final int items;

  @override
  State<_ResetConfirmDialog> createState() => _ResetConfirmDialogState();
}

class _ResetConfirmDialogState extends State<_ResetConfirmDialog> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.items;
    // Any case: the phone keyboard may not type capitals.
    final ok = _typed.text.trim().toUpperCase() == 'RESET';
    return Scaffold(
      appBar: AppBar(title: const Text('Reset Mere Saboot')),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 40, 20, 16), children: [
            Center(
              child: Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(color: AppColors.redSoft, borderRadius: BorderRadius.circular(28)),
                child: const Icon(Icons.warning_amber_rounded, size: 48, color: AppColors.red),
              ),
            ),
            const SizedBox(height: 22),
            const Text('This deletes your evidence', textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.15)),
            const SizedBox(height: 10),
            Text(
              'Your $n item${n == 1 ? '' : 's'} will be deleted for good. You can set a new password, but they cannot be opened without the old '
              'one, not even by us. Items protected from deletion stay locked and hidden until their protection ends.',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4),
            ),
            const SizedBox(height: 36),
            const FormLabel('Confirm'),
            TextField(
              key: const Key('reset-confirm'),
              controller: _typed,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: 'Type RESET to confirm'),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FilledButton(onPressed: ok ? () => Navigator.pop(context, true) : null, child: const Text('Reset Mere Saboot')),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep my evidence')),
          ]),
        ),
      ]),
    );
  }
}

/// Asks again before export, share or delete: fingerprint if it is on, else the password.
Future<bool> confirmVault(BuildContext context, String reason) =>
    AppScope.read(context).vault.confirm(reason, askPassword: () => askVaultPassword(context));

/// First use (or a fresh start after a forgotten password on an empty vault): set a password.
class VaultSetupView extends StatefulWidget {
  const VaultSetupView({super.key, required this.onDone, this.startOver = false});
  final Future<void> Function() onDone;

  /// Replaces a vault with no evidence whose password was forgotten.
  final bool startOver;

  @override
  State<VaultSetupView> createState() => _VaultSetupViewState();
}

class _VaultSetupViewState extends State<VaultSetupView> {
  late final VaultSession _vault = AppScope.read(context).vault;
  final _password = TextEditingController();
  final _again = TextEditingController();
  bool _fingerprint = true;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter a password.');
      return;
    }
    if (_password.text != _again.text) {
      setState(() => _error = 'The two passwords are not the same.');
      return;
    }
    setState(() => _error = null);
    try {
      await _vault.setup(_password.text, fingerprint: _fingerprint);
      await widget.onDone();
    } on VaultProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not set up the vault. Please try again.');
    }
  }

  bool _understood = false;

  @override
  Widget build(BuildContext context) => Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
            Text(widget.startOver ? 'Start a new vault. Your evidence, encrypted on your phone. Only you can open it.' : 'Your evidence, encrypted on your phone. Only you can open it.',
                style: const TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
            PasswordField(controller: _password, label: 'Set a password', hint: 'Enter a password'),
            PasswordField(controller: _again, label: 'Type it again', hint: 'Enter the same password', onSubmitted: (_) => _save()),
            const SizedBox(height: 14),
            AppCard(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
              child: Row(children: [
                const IconTile(Icons.fingerprint, size: 46),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Open with fingerprint', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    Text('Your password always works too', style: TextStyle(fontSize: 14.5, color: AppColors.muted)),
                  ]),
                ),
                Switch(key: const Key('setup-fingerprint'), value: _fingerprint, onChanged: (v) => setState(() => _fingerprint = v)),
              ]),
            ),
            const SizedBox(height: 14),
            const NoticeBox(
              text: 'If you forget your password, nobody can open your evidence. Not even Sarthi Rakshak. A longer password is harder for others to guess.',
              icon: Icons.warning_amber_rounded,
              color: AppColors.ink,
              background: AppColors.redSoft,
            ),
            CheckboxListTile(
              key: const Key('vault-understand'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _understood,
              onChanged: (v) => setState(() => _understood = v ?? false),
              title: const Text('I understand.'),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(_error!, key: const Key('vault-error'), style: const TextStyle(color: AppColors.red))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: BusyButton(label: widget.startOver ? 'Start new vault' : 'Set password', onPressed: () async {
            if (!_understood) {
              setState(() => _error = 'Tick "I understand" to continue.');
              return;
            }
            await _save();
          }),
        ),
      ]);
}

/// The vault is locked: password, or fingerprint if it is on for this phone.
class VaultUnlockView extends StatefulWidget {
  const VaultUnlockView({super.key, required this.onOpened, required this.onStartOver, this.autoFingerprint = true});
  final Future<void> Function() onOpened;

  /// Shows the fingerprint prompt at once (if fingerprint opening is on).
  final bool autoFingerprint;

  /// "Forgot password" on a vault with no evidence: set up a new one.
  final VoidCallback onStartOver;

  @override
  State<VaultUnlockView> createState() => _VaultUnlockViewState();
}

class _VaultUnlockViewState extends State<VaultUnlockView> {
  late final VaultSession _vault = AppScope.read(context).vault;
  final _password = TextEditingController();
  bool _fingerprint = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _vault.fingerprintOn().then((on) {
      if (!mounted) return;
      setState(() => _fingerprint = on);
      if (on && widget.autoFingerprint) _useFingerprint(); // offered straight away, like before
    });
  }

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter your password.');
      return;
    }
    setState(() => _error = null);
    try {
      await _vault.unlockWithPassword(_password.text);
      await widget.onOpened();
    } on VaultProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the vault. Please try again.');
    }
  }

  Future<void> _useFingerprint() async {
    setState(() => _error = null);
    try {
      if (await _vault.unlockWithFingerprint()) await widget.onOpened();
    } on VaultProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Fingerprint did not work. Use your password.');
    }
  }

  /// "Forgot password?": with the fingerprint on, open with it and set a new password (evidence
  /// kept). Otherwise (or by choice) reset: the old evidence is deleted and a new vault starts.
  Future<void> _forgot() async {
    var items = 0;
    try {
      items = (await AppScope.read(context).api.vaultUsage()).items;
    } catch (_) {}
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Forgot your password?'),
        content: Text([
          'The password cannot be recovered: nobody else can open your vault, not even Sarthi Rakshak.',
          if (_fingerprint)
            'Fingerprint opening is on for this phone: open with your fingerprint and set a new password. '
                'Your evidence stays.',
          if (items > 0)
            'Or reset Mere Saboot: you can use it again with a new password, but the evidence in it now is deleted.'
          else
            'Your vault has no evidence yet, so you can reset it and set a new password.',
        ].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(
            key: const Key('vault-reset'),
            style: TextButton.styleFrom(foregroundColor: AppColors.red),
            onPressed: () => Navigator.pop(d, 'reset'),
            child: const Text('Reset Mere Saboot'),
          ),
          if (_fingerprint)
            FilledButton(onPressed: () => Navigator.pop(d, 'fingerprint'), child: const Text('Use fingerprint')),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'fingerprint') return _fingerprintThenNewPassword();
    if (items > 0 && !await _confirmReset(items)) return;
    try {
      final r = await _vault.reset();
      if (!mounted) return;
      showInfo(
        context,
        r.keptLocked > 0
            ? 'Mere Saboot was reset. ${r.keptLocked} protected item${r.keptLocked == 1 ? '' : 's'} will be deleted when the protection ends. Set a new password.'
            : 'Mere Saboot was reset. Set a new password.',
      );
      widget.onStartOver();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not reset Mere Saboot. Please try again.');
    }
  }

  /// Opens with the fingerprint, then goes straight to "set a new password" (no old one needed).
  Future<void> _fingerprintThenNewPassword() async {
    try {
      if (!await _vault.unlockWithFingerprint()) return;
      await widget.onOpened();
      if (mounted) await Navigator.push(context, MaterialPageRoute(builder: (_) => const VaultPasswordScreen()));
    } on VaultProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Fingerprint did not work.');
    }
  }

  /// The user must type RESET: this deletes evidence for good.
  Future<bool> _confirmReset(int items) async =>
      await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _ResetConfirmDialog(items: items))) == true;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.fromLTRB(20, 40, 20, 24), children: [
        const VaultHero(),
        const SizedBox(height: 22),
        const Text('Your evidence is locked', textAlign: TextAlign.center, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Text(_fingerprint ? 'Open it with your fingerprint or password.' : 'Open it with your password.',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, color: AppColors.muted)),
        const SizedBox(height: 40),
        PasswordField(controller: _password, label: 'Password', onSubmitted: (_) => _open()),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, key: const Key('vault-error'), style: const TextStyle(color: AppColors.red))),
        const SizedBox(height: 16),
        BusyButton(label: 'Open', onPressed: _open),
        if (_fingerprint) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('vault-fingerprint'),
            onPressed: _useFingerprint,
            icon: const Icon(Icons.fingerprint),
            label: const Text('Use fingerprint'),
          ),
        ],
        const SizedBox(height: 8),
        TextButton(onPressed: _forgot, child: const Text('Forgot password?', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17))),
      ]);
}

/// Mere Saboot → Password: change it, and turn fingerprint opening on or off. The vault must be open.
class VaultPasswordScreen extends StatefulWidget {
  const VaultPasswordScreen({super.key});

  @override
  State<VaultPasswordScreen> createState() => _VaultPasswordScreenState();
}

class _VaultPasswordScreenState extends State<VaultPasswordScreen> {
  late final VaultSession _vault = AppScope.read(context).vault;
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _again = TextEditingController();
  bool? _fingerprint;
  String? _error;

  @override
  void initState() {
    super.initState();
    _vault.fingerprintOn().then((on) {
      if (mounted) setState(() => _fingerprint = on);
    });
  }

  @override
  void dispose() {
    _current.dispose();
    _password.dispose();
    _again.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    if (_password.text.isEmpty) {
      setState(() => _error = 'Enter a new password.');
      return;
    }
    if (_password.text != _again.text) {
      setState(() => _error = 'The two new passwords are not the same.');
      return;
    }
    setState(() => _error = null);
    try {
      // Opened with the fingerprint: no old password needed (forgotten password, evidence kept).
      await _vault.changePassword(_vault.openedWithFingerprint ? null : _current.text, _password.text);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle_outline, color: AppColors.green, size: 40),
          title: const Text('Password changed'),
          content: const Text('Use the new password from now on. Your evidence is unchanged.'),
          actions: [
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(c),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      if (mounted) Navigator.pop(context);
    } on VaultProblem catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not change the password. Please try again.');
    }
  }

  Future<void> _setFingerprint(bool on) async {
    try {
      final ok = await _vault.setFingerprint(on);
      if (mounted && ok) setState(() => _fingerprint = on);
    } on VaultProblem catch (e) {
      if (mounted) showInfo(context, e.message);
    } catch (_) {
      if (mounted) showInfo(context, 'Could not change fingerprint opening. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Password')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 16, 20, 32), children: [
          if (_fingerprint != null)
            SwitchListTile(
              key: const Key('fingerprint-switch'),
              contentPadding: EdgeInsets.zero,
              value: _fingerprint!,
              onChanged: _setFingerprint,
              title: const Text('Open with fingerprint', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('On this phone. The password always works too.'),
            ),
          const SizedBox(height: 12),
          const SectionLabel('Change password'),
          if (_vault.openedWithFingerprint)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: NoticeBox(
                key: Key('no-old-password'),
                text: 'You opened Mere Saboot with your fingerprint, so you can set a new password without the old one.',
                icon: Icons.fingerprint,
                color: AppColors.green,
                background: AppColors.greenSoft,
              ),
            )
          else ...[
            PasswordField(controller: _current, label: 'Current password'),
            const SizedBox(height: 12),
          ],
          PasswordField(controller: _password, label: 'New password'),
          const SizedBox(height: 12),
          PasswordField(controller: _again, label: 'Type the new password again', onSubmitted: (_) => _change()),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, key: const Key('vault-error'), style: const TextStyle(color: AppColors.red))),
          const SizedBox(height: 20),
          BusyButton(label: 'Change password', onPressed: _change),
          const SizedBox(height: 14),
          const NoticeBox(text: 'If you forget your password, nobody can open your evidence, not even Sarthi Rakshak.'),
        ]),
      );
}
