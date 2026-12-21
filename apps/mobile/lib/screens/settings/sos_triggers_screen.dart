import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../api/api_client.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Settings → SOS triggers (features 1–5): shake, voice, drive mode, fall, discreet mode.
class SosTriggersScreen extends StatefulWidget {
  const SosTriggersScreen({super.key});

  @override
  State<SosTriggersScreen> createState() => _SosTriggersScreenState();
}

class _SosTriggersScreenState extends State<SosTriggersScreen> {
  late final AppState _state = AppScope.read(context);
  /// The switch moves at once (see AppState.saveTriggers); only a refusal is shown here.
  Future<void> _save(Map<String, Object?> change) async {
    try {
      await _state.saveTriggers(change);
    } on ApiException catch (e) {
      if (mounted) showInfo(context, e.message);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _practice() async {
    final g = ((_state.me?.rules['detection.shake_g_x10'] ?? 25) / 10).toDouble();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        title: Text('Shake your phone now'),
        content: Text('Shake it hard 3 times. This is only practice: no SOS will be sent.'),
      ),
    );
    final ok = await _state.engine.practiceShake(g: g).catchError((_) => false);
    if (!mounted) return;
    Navigator.pop(context);
    showInfo(context, ok ? 'Shake felt. That is how hard to shake for an SOS.' : 'No shake felt. Shake harder, 3 times quickly.');
  }

  Future<bool> _betaOk(String title, String text) => confirm(context, title, text, yes: 'Turn on');

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.triggers;
    final seconds = state.me?.rules['detection.countdown_seconds'] ?? 10;
    return Scaffold(
      appBar: AppBar(title: const Text('SOS triggers')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
          const Text('More ways to start an SOS when you cannot reach the button. Every one starts a countdown first, so you can cancel a mistake.',
              style: TextStyle(color: AppColors.muted, fontSize: 15, height: 1.4)),
          const SizedBox(height: 16),
          if (state.feature('shake')) ...[
            const SectionLabel('Shake to SOS'),
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Row(children: [
                  IconTile(Icons.vibration, size: 40),
                  SizedBox(width: 14),
                  Expanded(child: Text('Shake the phone hard 3 times', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
                ]),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'off', label: Text('Off')),
                      ButtonSegment(value: 'journey', label: Text('Journeys')),
                      ButtonSegment(value: 'always', label: Text('Always')),
                    ],
                    selected: {t.shakeMode},
                    onSelectionChanged: (v) => _save({'shakeMode': v.first}),
                  ),
                ),
                if (t.shakeMode == 'always')
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('A small notification stays on while shake is always on. It uses a little more battery.',
                        style: TextStyle(color: AppColors.muted, fontSize: 13.5, height: 1.35)),
                  ),
                const SizedBox(height: 8),
                TextButton.icon(onPressed: _practice, icon: const Icon(Icons.play_circle_outline), label: const Text('Try a practice shake')),
              ]),
            ),
            const SizedBox(height: 16),
          ],
          if (state.feature('voice')) ...[
            const SectionLabel('Voice SOS'),
            MenuGroup(children: [
              MenuRow(
                icon: Icons.record_voice_over_outlined,
                title: 'Say your own phrase',
                subtitle: state.voicePhrase.isEmpty
                    ? 'Not set up'
                    : (t.voiceOn ? '${state.voiceAlways ? 'Always on' : 'On during journeys'}: "${state.voicePhrase}"' : 'Off'),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VoiceSetupScreen())),
              ),
            ]),
          ],
          if (state.feature('crash') || state.feature('fall')) ...[
            const SectionLabel('Automatic (beta)'),
            AppCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                if (state.feature('crash'))
                  SwitchListTile(
                    secondary: const IconTile(Icons.directions_car_outlined, size: 40),
                    title: const Text('Drive mode', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: const Text('A hard crash in a vehicle starts a loud countdown'),
                    value: t.driveMode,
                    onChanged: (v) async {
                      if (v &&
                          !await _betaOk('Drive mode (beta)',
                              'When the phone feels a hard crash while you are in a vehicle, a loud $seconds-second countdown starts. If you do not tap "I\'m OK", your guardians get an SOS.\n\nIt may not detect every crash, and a dropped phone can start it.')) {
                        return;
                      }
                      if (v) await Permission.activityRecognition.request();
                      await _save({'driveMode': v});
                    },
                  ),
                if (state.feature('crash') && state.feature('fall')) const Divider(height: 1, indent: 72, color: Color(0xFFF0ECE7)),
                if (state.feature('fall'))
                  SwitchListTile(
                    secondary: const IconTile(Icons.personal_injury_outlined, size: 40),
                    title: const Text('Fall detection', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: const Text('A hard fall and no movement starts a loud countdown'),
                    value: t.fallOn,
                    onChanged: (v) async {
                      if (v &&
                          !await _betaOk('Fall detection (beta)',
                              'If the phone feels a fall and then no movement, a loud $seconds-second countdown starts. If you do not tap "I\'m OK", your guardians get an SOS.\n\nIt may not detect every fall, and dropping the phone can start it.')) {
                        return;
                      }
                      await _save({'fallOn': v});
                    },
                  ),
              ]),
            ),
            const SizedBox(height: 16),
          ],
          const SectionLabel('Discreet mode'),
          MenuGroup(children: [
            MenuRow(
              icon: Icons.visibility_off_outlined,
              title: 'Discreet mode',
              subtitle: 'A plain widget, a quiet countdown, an SOS button in the journey notification',
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DiscreetModeScreen())),
            ),
          ]),
          const NoticeBox(text: 'Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.'),
        ]),
    );
  }
}

/// Voice SOS setup: language, offline model download, phrase said 3 times, test.
class VoiceSetupScreen extends StatefulWidget {
  const VoiceSetupScreen({super.key});

  @override
  State<VoiceSetupScreen> createState() => _VoiceSetupScreenState();
}

class _VoiceSetupScreenState extends State<VoiceSetupScreen> {
  late final AppState _state = AppScope.read(context);
  late final _phrase = TextEditingController(text: _state.voicePhrase);
  late String _lang = _state.voiceLang;
  bool? _hasModel;

  /// The other language's model is already on this phone (each language has its own).
  bool _otherHasModel = false;

  String _languageName(String lang) => lang == 'hi' ? 'Hindi' : 'English';
  bool _downloading = false;
  int _heard = 0; // times the phrase was heard in setup (3 needed)
  bool _preparing = false; // loading the voice model: the microphone is not on yet
  bool _listening = false;

  /// How long one setup try listens.
  static const _listenSeconds = 10;
  String? _error;

  /// A word of the phrase the voice model does not know: shown under the phrase box, where the
  /// user fixes it (at the bottom of the screen it was missed and the button seemed dead).
  String? _phraseError;

  @override
  void initState() {
    super.initState();
    _checkModel();
  }

  @override
  void dispose() {
    _phrase.dispose();
    super.dispose();
  }

  Future<void> _checkModel() async {
    final lang = _lang;
    final has = await _state.engine.voiceHasModel(lang).catchError((_) => false);
    final other = await _state.engine.voiceHasModel(lang == 'hi' ? 'en' : 'hi').catchError((_) => false);
    if (mounted && lang == _lang) {
      setState(() {
        _hasModel = has;
        _otherHasModel = other;
      });
    }
  }

  Future<void> _download() async {
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      await _state.engine.voiceDownload(_lang);
      await _checkModel();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not download. Check your internet and try again.');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  /// Listening all day hears much more talk than a journey: a longer phrase keeps false alarms rare.
  static const _alwaysWords = 3;
  static const _alwaysWordsText = 'To listen always, use a phrase of 3 to 5 words, so normal talk does not start an SOS.';

  Future<void> _setAlways(bool on) async {
    if (on == _state.voiceAlways) return;
    if (on) {
      if (_state.voicePhrase.trim().split(RegExp(r'\s+')).length < _alwaysWords) {
        setState(() => _phraseError = _alwaysWordsText);
        showInfo(context, _alwaysWordsText);
        return;
      }
      final ok = await confirm(
        context,
        'Listen always?',
        'The microphone stays on all day, also with the app closed or the screen locked. The phone only listens for '
            'your phrase: nothing is recorded or sent.\n\n'
            '• It uses more battery.\n'
            '• Android shows the microphone sign and our notification all the time.\n'
            '• It cannot listen during a call.\n'
            '• After a phone restart, open the app once to turn it on again.',
        yes: 'Listen always',
      );
      if (!ok || !mounted) return;
      final mic = await Permission.microphone.request();
      if (!mounted) return;
      if (!mic.isGranted) {
        showInfo(context, 'Allow the microphone for Voice SOS.');
        return;
      }
    }
    try {
      await _state.saveVoiceAlways(on);
      if (!on || !mounted) return;
      final free = await _state.engine.batteryOptimisationOff().catchError((_) => true);
      if (mounted && !free) {
        showInfo(context, 'Set battery to "No restrictions" in Safety setup, or the phone may stop Voice SOS.');
      }
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  String? _phraseProblem() {
    final words = _phrase.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words < 2) return 'Use 2 to 5 words that you would not say by mistake.';
    if (words > 5) return 'Use at most 5 words.';
    if (_state.voiceAlways && words < _alwaysWords) return _alwaysWordsText;
    // Each voice model only knows words in its own script ("mujhe bachao" is unknown to Hindi).
    if (_lang == 'hi' && RegExp('[A-Za-z]').hasMatch(_phrase.text)) {
      return 'For Hindi, type the phrase in Hindi letters, e.g. "मुझे बचाओ". '
          'The Hindi voice model does not know words written in English letters.';
    }
    if (_lang == 'en' && RegExp('[ऀ-ॿ]').hasMatch(_phrase.text)) {
      return 'For English, type the phrase in English letters, or choose हिंदी above.';
    }
    return null;
  }

  /// What happened on the last try (green), e.g. "Heard 2 of 3".
  String? _ok;

  Future<void> _listen() async {
    final p = _phraseProblem();
    if (p != null) {
      // Under the phrase box, where it is fixed.
      setState(() => _phraseError = p);
      return;
    }
    setState(() {
      _error = null;
      _phraseError = null;
      _ok = null;
    });
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      setState(() => _error = 'Allow the microphone for Voice SOS.');
      if (mic.isPermanentlyDenied) await openAppSettings();
      return;
    }
    // The offline model is needed to listen: download it first if this phone does not have it.
    if (_hasModel != true) {
      await _download();
      if (_hasModel != true) return;
    }
    if (!mounted) return;
    // Only say "say it now" once the model is loaded and the microphone can start at once;
    // words said while it was still loading were lost before. (A failure here is reported by
    // voiceTest below.)
    setState(() => _preparing = true);
    await _state.engine.voicePrepare(_lang).catchError((_) => false);
    if (!mounted) return;
    setState(() {
      _preparing = false;
      _listening = true;
    });
    final status = await _state.engine.voiceTest(_lang, _phrase.text.trim(), seconds: _listenSeconds).catchError((_) => 'error');
    if (!mounted) return;
    setState(() {
      _listening = false;
      if (status == 'heard') {
        _heard++;
        _ok = _heard >= 3 ? 'Heard 3 of 3. Voice SOS is ready.' : 'Heard $_heard of 3. Say it again.';
      } else if (status.startsWith('unknown:')) {
        _heard = 0;
        final language = _lang == 'hi' ? 'Hindi' : 'English';
        _phraseError = 'The $language voice model does not know: ${status.substring(8)}. '
            'Names are often not known. Change the phrase to 2 to 5 common $language words.';
      } else {
        _error = switch (status) {
          'not_heard' => 'Did not hear the phrase. Say all the words clearly, at a normal volume, within $_listenSeconds seconds.',
          'no_mic' => 'Allow the microphone for Voice SOS.',
          'no_model' => 'The voice model is missing or damaged. Download it again.',
          _ => 'Listening could not start. Close other apps using the microphone and try again.',
        };
        if (status == 'no_model') _hasModel = false;
      }
    });
    if (_heard >= 3 && status == 'heard') {
      try {
        await _state.saveVoicePhrase(_phrase.text.trim(), _lang);
        await _state.saveTriggers({'voiceOn': true});
        if (mounted) showInfo(context, _state.voiceAlways ? 'Voice SOS is on.' : 'Voice SOS is on during journeys.');
      } catch (e) {
        if (mounted) showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final ready = _hasModel == true;
    return Scaffold(
      appBar: AppBar(title: const Text('Voice SOS')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        const Text(
            'Say your phrase and an SOS countdown starts. The phone listens on its own, offline: nothing you say is recorded or sent.',
            style: TextStyle(color: AppColors.muted, fontSize: 15, height: 1.4)),
        const SizedBox(height: 16),
        if (state.voicePhrase.isNotEmpty)
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              SwitchListTile(
                title: const Text('Voice SOS', style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('"${state.voicePhrase}"'),
                value: state.triggers.voiceOn,
                onChanged: (v) => _state.saveTriggers({'voiceOn': v}).catchError((Object e) {
                  if (context.mounted) showError(context, e);
                }),
              ),
              if (state.triggers.voiceOn) ...[
                const Divider(height: 1, color: Color(0xFFF0ECE7)),
                for (final (always, title, text) in const [
                  (false, 'Only during journeys', 'Uses less battery'),
                  (true, 'Always', 'Also with the app closed or the screen locked. Uses more battery.'),
                ])
                  ListTile(
                    key: Key(always ? 'voice-always' : 'voice-journeys'),
                    selected: state.voiceAlways == always,
                    leading: Icon(state.voiceAlways == always ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                        color: state.voiceAlways == always ? AppColors.red : AppColors.muted),
                    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
                    subtitle: Text(text, style: const TextStyle(color: AppColors.muted)),
                    onTap: () => _setAlways(always),
                  ),
              ],
            ]),
          ),
        if (state.triggers.voiceOn && state.engineState.voicePaused)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: NoticeBox(
              key: Key('voice-paused'),
              text: 'Voice SOS cannot hear you now. Check that the microphone is allowed and no call or other app is using it. '
                  'It tries again by itself.',
            ),
          ),
        const SizedBox(height: 16),
        const SectionLabel('1. Language'),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 'en', label: Text('English')), ButtonSegment(value: 'hi', label: Text('हिंदी'))],
          selected: {_lang},
          onSelectionChanged: (v) {
            setState(() {
              _lang = v.first;
              _hasModel = null;
              _heard = 0;
              _phraseError = null;
            });
            _checkModel();
          },
        ),
        const SizedBox(height: 12),
        AppCard(
          child: Row(children: [
            IconTile(ready ? Icons.check_circle_outline : Icons.download_outlined, color: ready ? AppColors.green : AppColors.red, size: 40),
            const SizedBox(width: 14),
            Expanded(
              child: _downloading
                  ? ValueListenableBuilder<int>(
                      valueListenable: state.voiceDownload,
                      builder: (_, p, _) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Downloading… $p%', style: const TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: p / 100, color: AppColors.red),
                      ]),
                    )
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        ready
                            ? '${_languageName(_lang)} voice model ready (works offline)'
                            : 'Download the ${_languageName(_lang)} voice model (about 40 MB, once)',
                        key: const Key('voice-model-title'),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (!ready && _otherHasModel) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Each language has its own model. Your ${_languageName(_lang == 'hi' ? 'en' : 'hi')} '
                          'model is already on this phone.',
                          key: const Key('voice-model-other'),
                          style: const TextStyle(color: AppColors.muted, fontSize: 13.5, height: 1.35),
                        ),
                      ],
                    ]),
            ),
            if (!ready && !_downloading && _hasModel != null) TextButton(onPressed: _download, child: const Text('Download')),
          ]),
        ),
        const SizedBox(height: 16),
        const SectionLabel('2. Your phrase'),
        TextField(
          controller: _phrase,
          maxLength: 60,
          onChanged: (_) => setState(() {
            _heard = 0;
            _ok = null;
            _phraseError = null;
          }),
          decoration: InputDecoration(
            hintText: _lang == 'hi' ? 'उदाहरण: "मुझे बचाओ मदद करो"' : 'e.g. "please help me now"',
            errorText: _phraseError,
            errorMaxLines: 4,
          ),
        ),
        const SizedBox(height: 4),
        const SectionLabel('3. Say it 3 times'),
        AppCard(
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < 3; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(i < _heard ? Icons.check_circle : Icons.radio_button_unchecked, color: i < _heard ? AppColors.green : AppColors.line, size: 32),
                ),
            ]),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('voice-listen'),
                onPressed: _preparing || _listening || _downloading ? null : _listen,
                icon: Icon(_listening ? Icons.hearing : Icons.mic),
                label: Text(_preparing
                    ? 'Getting ready… wait'
                    : _listening
                        ? 'Listening… say it now'
                        : (_heard >= 3 ? 'Test again' : (ready ? 'Tap, then say your phrase' : 'Download and say your phrase'))),
              ),
            ),
            if (_preparing || _listening) ...[
              const SizedBox(height: 12),
              const LinearProgressIndicator(color: AppColors.red),
              const SizedBox(height: 6),
              Text(_preparing ? 'Starting the microphone. Do not speak yet.' : 'Listening for $_listenSeconds seconds',
                  key: const Key('voice-status'), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
          ]),
        ),
        if (_ok != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: NoticeBox(key: const Key('voice-ok'), text: _ok!, icon: Icons.check_circle_outline, color: AppColors.green, background: AppColors.greenSoft),
          ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, key: const Key('voice-error'), style: const TextStyle(color: AppColors.red))),
        const SizedBox(height: 16),
        const NoticeBox(
          key: Key('voice-requirements'),
          text: 'Voice SOS needs:\n'
              '• The microphone allowed for Sarthi Rakshak.\n'
              '• The voice model downloaded once (about 40 MB). After that it works offline.\n'
              '• A journey on, or "Always" chosen above. It also works with the screen off or the app in the background.\n'
              '• For "Always": a phrase of 3 words or more, battery set to "No restrictions", and the app opened once after a phone restart.\n'
              'Use 2 to 5 common words you would not say by mistake. It may miss the phrase in a very noisy place, so keep the SOS button handy.',
        ),
      ]),
    );
  }
}

/// Discreet mode (feature 5).
/// Discreet mode: show or hide the rounded box behind the "Quick help" widget's symbol.
class _WidgetTileSwitch extends StatefulWidget {
  const _WidgetTileSwitch();

  @override
  State<_WidgetTileSwitch> createState() => _WidgetTileSwitchState();
}

class _WidgetTileSwitchState extends State<_WidgetTileSwitch> {
  late final _engine = AppScope.read(context).engine;
  bool _on = true;

  @override
  void initState() {
    super.initState();
    _engine.widgetTile().then((on) {
      if (mounted) setState(() => _on = on);
    }).catchError((_) {});
  }

  Future<void> _set(bool on) async {
    setState(() => _on = on); // moves at once; widgets on the home screen follow
    try {
      await _engine.setWidgetTile(on);
    } catch (_) {
      if (!mounted) return;
      setState(() => _on = !on);
      showInfo(context, 'Could not change the widget. Please try again.');
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        key: const Key('widget-tile'),
        isThreeLine: true,
        secondary: const IconTile(Icons.crop_square, size: 40),
        title: const Text('Box behind the widget', style: TextStyle(fontWeight: FontWeight.w600)),
        subtitle: const Text('Off: only the symbol and "Quick help" on your wallpaper'),
        value: _on,
        onChanged: _set,
      );
}

class DiscreetModeScreen extends StatelessWidget {
  const DiscreetModeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final t = state.triggers;
    Future<void> save(Map<String, Object?> c) => state.saveTriggers(c).catchError((Object e) {
          if (context.mounted) showError(context, e);
        });
    return Scaffold(
      appBar: AppBar(title: const Text('Discreet mode')),
      body: ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
        const Text('For when someone may be watching your screen.', style: TextStyle(color: AppColors.muted, fontSize: 15, height: 1.4)),
        const SizedBox(height: 16),
        MenuGroup(label: 'On your home screen', children: [
          MenuRow(
            icon: Icons.widgets_outlined,
            title: 'Add a plain widget',
            subtitle: 'Called "Quick help". One tap starts a quiet SOS countdown.',
            onTap: () async {
              final ok = await state.engine.pinWidget().catchError((_) => false);
              if (context.mounted && !ok) showInfo(context, 'Long-press your home screen → Widgets → Sarthi Rakshak.');
            },
          ),
          // One way only: the plain widget. The old "Add a shortcut" did the same thing but showed
          // the app's own logo, which is less discreet.
          const _WidgetTileSwitch(),
        ]),
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(children: [
            SwitchListTile(
              secondary: const IconTile(Icons.volume_off_outlined, size: 40),
              isThreeLine: true, // the description wraps: a two-line row cut the title off
              title: const Text('Quiet countdown', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('No sound and a dark screen when an SOS starts'),
              value: t.quietCountdown,
              onChanged: (v) => save({'quietCountdown': v}),
            ),
            const Divider(height: 1, indent: 72, color: Color(0xFFF0ECE7)),
            SwitchListTile(
              secondary: const IconTile(Icons.notifications_active_outlined, size: 40),
              isThreeLine: true,
              title: const Text('SOS in notification', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Start an SOS from the journey notification, without opening the app'),
              value: t.journeySosButton,
              onChanged: (v) => save({'journeySosButton': v}),
            ),
          ]),
        ),
      ]),
    );
  }
}
