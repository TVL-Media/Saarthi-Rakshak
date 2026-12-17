import 'package:flutter/material.dart';

import '../../config.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../legal/legal_screen.dart';

/// Terms and privacy, before anything else (A1 consent).
class ConsentScreen extends StatefulWidget {
  const ConsentScreen({super.key});

  @override
  State<ConsentScreen> createState() => _ConsentScreenState();
}

class _ConsentScreenState extends State<ConsentScreen> {
  bool _agreed = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              children: [
                const Text('Your information',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                const SizedBox(height: 12),
                const Text('Here is how Sarthi Rakshak uses your information.',
                    style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.35)),
                const SizedBox(height: 18),
                const AppCard(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Column(children: [
                    _Point(Icons.location_on_outlined, 'Location',
                        'Shared with guardians only during an SOS or a journey you start'),
                    _Point(Icons.mic_none, 'Audio and photos',
                        'Recorded in an SOS. Audio plays only on your phone'),
                    _Point(Icons.group_outlined, 'Guardians', 'The names and numbers you add'),
                    _Point(Icons.lock_outline, 'Mere Saboot', 'Encrypted on your phone. We cannot open it',
                        last: true),
                  ]),
                ),
                const SizedBox(height: 16),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Checkbox(
                    key: const Key('consent-check'),
                    value: _agreed,
                    activeColor: AppColors.red,
                    side: const BorderSide(color: Color(0xFF8793A5), width: 1.5),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    onChanged: (v) => setState(() => _agreed = v ?? false),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Wrap(children: const [
                        Text('I am 18 or older and agree to the ', style: TextStyle(fontSize: 16)),
                        _Link('Privacy Policy', LegalPage.privacy),
                        Text('.', style: TextStyle(fontSize: 16)),
                      ]),
                    ),
                  ),
                ]),
                const SizedBox(height: 14),
                const NoticeBox(
                  icon: Icons.warning_amber_rounded,
                  color: AppColors.ink,
                  background: AppColors.redSoft,
                  text: 'This is not an emergency service. In an emergency, call 112.',
                ),
                const SizedBox(height: 12),
                const Text(AppConfig.notMonitoring,
                    style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.35)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: BusyButton(
              label: 'Agree and continue',
              onPressed: !_agreed
                  ? null
                  : () async {
                      try {
                        await AppScope.read(context).giveConsent();
                      } catch (e) {
                        if (context.mounted) showError(context, e);
                      }
                    },
            ),
          ),
        ]),
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.icon, this.title, this.text, {this.last = false});
  final IconData icon;
  final String title;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(icon, size: 50),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(text, style: const TextStyle(fontSize: 15, color: AppColors.muted, height: 1.3)),
              ]),
            ),
          ]),
        ),
        if (!last) const Divider(height: 1, indent: 80, endIndent: 16, color: AppColors.line),
      ]);
}

class _Link extends StatelessWidget {
  const _Link(this.text, this.page);
  final String text;
  final LegalPage page;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => LegalScreen.open(context, page),
        child: Text(text, style: const TextStyle(fontSize: 16, color: AppColors.red, fontWeight: FontWeight.w700)),
      );
}
