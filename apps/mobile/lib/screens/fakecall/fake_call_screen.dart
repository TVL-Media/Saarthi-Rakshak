import 'dart:async';

import 'package:flutter/material.dart';

import '../../engine/engine.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Fake call (design frame 17). Runs only on the phone: nothing is sent or logged.
class FakeCallScreen extends StatefulWidget {
  const FakeCallScreen({super.key});

  @override
  State<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends State<FakeCallScreen> {
  final _caller = TextEditingController(text: 'Mom');
  int _delay = 5;

  @override
  void dispose() {
    _caller.dispose();
    super.dispose();
  }

  void _start() {
    final name = _caller.text.trim().isEmpty ? 'Mom' : _caller.text.trim();
    if (_delay == 0) {
      showInfo(context, 'Calling…');
      openFakeCall(context, name);
      return;
    }
    // The wait runs in the native engine: it still rings after the user leaves the app.
    AppScope.read(context).engine.scheduleFakeCall(name, _delay).then(
          (_) {
            if (mounted) showInfo(context, 'Your phone will ring in $_delay seconds. You can leave the app.');
          },
          onError: (_) {
            if (mounted) showInfo(context, 'Could not start the fake call. Please try again.');
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          const ScreenTitle('Fake Call', subtitle: 'Exit uncomfortable situations with a realistic incoming call.'),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
            decoration: BoxDecoration(
              color: AppColors.night,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(children: [
              Initials(_caller.text, size: 76),
              const SizedBox(height: 12),
              const Text('Incoming Call', style: TextStyle(color: Colors.white70, fontSize: 14)),
              const SizedBox(height: 2),
              Text(_caller.text.isEmpty ? 'Mom' : _caller.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w700)),
              const Text('Mobile', style: TextStyle(color: Colors.white60)),
              const SizedBox(height: 18),
              const Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                CircleAvatar(radius: 20, backgroundColor: AppColors.red, child: Icon(Icons.call_end, color: Colors.white, size: 20)),
                CircleAvatar(radius: 20, backgroundColor: Color(0xFF22C55E), child: Icon(Icons.call, color: Colors.white, size: 20)),
              ]),
            ]),
          ),
          const SizedBox(height: 24),
          const SectionLabel('Caller name'),
          TextField(
            controller: _caller,
            onChanged: (_) => setState(() {}),
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.person_outline), hintText: 'Caller name'),
          ),
          const SizedBox(height: 20),
          const SectionLabel('Call delay'),
          Row(children: [
            for (final (n, (value, label)) in const [(0, 'Now'), (5, '5 sec'), (30, '30 sec'), (60, '1 min')].indexed) ...[
              if (n > 0) const SizedBox(width: 8),
              Expanded(
                child: Material(
                  color: _delay == value ? AppColors.red : Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: _delay == value ? AppColors.red : AppColors.line),
                  ),
                  child: InkWell(
                    key: Key('delay-$value'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() => _delay = value),
                    child: SizedBox(
                      height: 48,
                      child: Center(
                        child: Text(label,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: _delay == value ? Colors.white : AppColors.ink,
                            )),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ]),
          const SizedBox(height: 28),
          FilledButton.icon(onPressed: _start, icon: const Icon(Icons.phone_in_talk_outlined), label: const Text('Start Fake Call')),
        ],
      ),
    );
  }
}

/// Opens the ringing call screen (from the Fake Call screen, or a fake call notification).
Future<void> openFakeCall(BuildContext context, String caller, {bool answered = false}) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => IncomingCallScreen(caller: caller, answered: answered),
    ));

/// Full-screen ringing call that looks like the phone's own call screen. Answer shows a call in
/// progress with the usual buttons (mute, keypad, speaker, hold): they only change on screen,
/// as there is no real call.
class IncomingCallScreen extends StatefulWidget {
  const IncomingCallScreen({super.key, required this.caller, this.answered = false});
  final String caller;

  /// Opened with Answer on the call notification: starts as a call in progress, no ringing.
  final bool answered;

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  bool _answered = false;
  int _seconds = 0;
  Timer? _timer;
  bool _mute = false;
  bool _speaker = false;
  bool _hold = false;
  bool _keypad = false;
  String _typed = '';

  /// Kept from the start: while the screen closes it can no longer look the engine up, and the
  /// ringtone must always stop (Decline, End, Back or swipe).
  late final SafetyEngine _engine = AppScope.read(context).engine;

  @override
  void initState() {
    super.initState();
    // A scheduled call rang with a notification: this screen takes over from it.
    _engine.cancelFakeCall().catchError((_) {});
    if (widget.answered) {
      _answered = true; // no setState in initState
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _seconds++));
    } else {
      _engine.startRingtone().catchError((_) {});
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _engine.stopRingtone().catchError((_) {});
    super.dispose();
  }

  void _answer() {
    _engine.stopRingtone().catchError((_) {});
    setState(() => _answered = true);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _seconds++));
  }

  void _hangUp() {
    _timer?.cancel();
    _engine.stopRingtone().catchError((_) {});
    Navigator.pop(context);
  }

  String get _time => '${(_seconds ~/ 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF26364A), Color(0xFF141C27), Color(0xFF0B0F15)],
          ),
        ),
        // Fills the screen; scrolls only on a very short screen instead of cutting buttons off.
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(child: _answered ? _inCall() : _ringing()),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _caller({required String line, double avatar = 116}) => Column(children: [
        _Avatar(widget.caller, size: avatar),
        const SizedBox(height: 20),
        Text(widget.caller,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w400, letterSpacing: 0.2)),
        const SizedBox(height: 8),
        Text(line, style: const TextStyle(color: Color(0xFFB8C2CF), fontSize: 16, letterSpacing: 0.3)),
      ]);

  Widget _ringing() => Column(children: [
        const SizedBox(height: 28),
        const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.phone_in_talk, color: Color(0xFFB8C2CF), size: 16),
          SizedBox(width: 6),
          Text('Incoming call', style: TextStyle(color: Color(0xFFB8C2CF), fontSize: 15, letterSpacing: 0.4)),
        ]),
        const SizedBox(height: 48),
        _caller(line: 'Mobile'),
        const Spacer(),
        // Quiet extras the phone's own screen has: they do nothing here.
        const Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          _Extra(icon: Icons.alarm, label: 'Remind me'),
          _Extra(icon: Icons.message_outlined, label: 'Message'),
        ]),
        const SizedBox(height: 40),
        Padding(
          padding: const EdgeInsets.fromLTRB(44, 0, 44, 52),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _RoundButton(color: const Color(0xFFE5393F), icon: Icons.call_end, label: 'Decline', onTap: _hangUp),
            _RoundButton(color: const Color(0xFF1FB35A), icon: Icons.call, label: 'Answer', onTap: _answer),
          ]),
        ),
      ]);

  Widget _inCall() => Column(children: [
        const SizedBox(height: 40),
        _caller(line: _hold ? 'On hold' : _time, avatar: _keypad ? 64 : 104),
        if (!_keypad) ...[
          const SizedBox(height: 6),
          const Text('Mobile', style: TextStyle(color: Color(0xFF8C97A5), fontSize: 14)),
        ],
        const Spacer(),
        if (_keypad) _dialPad() else _controls(),
        const SizedBox(height: 28),
        Stack(alignment: Alignment.center, children: [
          const SizedBox(width: double.infinity, height: 72),
          _RoundButton(key: const Key('end-call'), color: const Color(0xFFE5393F), icon: Icons.call_end, onTap: _hangUp),
          if (_keypad)
            Positioned(
              right: 40,
              child: TextButton(
                onPressed: () => setState(() => _keypad = false),
                child: const Text('Hide', style: TextStyle(color: Colors.white, fontSize: 16)),
              ),
            ),
        ]),
        const SizedBox(height: 44),
      ]);

  Widget _controls() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            _Toggle(icon: _mute ? Icons.mic_off : Icons.mic_none, label: 'Mute', on: _mute, onTap: () => setState(() => _mute = !_mute)),
            _Toggle(icon: Icons.dialpad, label: 'Keypad', onTap: () => setState(() => _keypad = true)),
            _Toggle(
                icon: _speaker ? Icons.volume_up : Icons.volume_up_outlined,
                label: 'Speaker',
                on: _speaker,
                onTap: () => setState(() => _speaker = !_speaker)),
          ]),
          const SizedBox(height: 26),
          Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            const _Toggle(icon: Icons.person_add_alt_1_outlined, label: 'Add call'),
            const _Toggle(icon: Icons.videocam_outlined, label: 'Video call'),
            _Toggle(icon: Icons.pause, label: 'Hold', on: _hold, onTap: () => setState(() => _hold = !_hold)),
          ]),
        ]),
      );

  Widget _dialPad() {
    const keys = [
      ('1', ''), ('2', 'ABC'), ('3', 'DEF'),
      ('4', 'GHI'), ('5', 'JKL'), ('6', 'MNO'),
      ('7', 'PQRS'), ('8', 'TUV'), ('9', 'WXYZ'),
      ('*', ''), ('0', '+'), ('#', ''),
    ];
    return Column(children: [
      SizedBox(
        height: 40,
        child: Text(_typed, key: const Key('typed'), style: const TextStyle(color: Colors.white, fontSize: 30, letterSpacing: 2)),
      ),
      const SizedBox(height: 8),
      for (var r = 0; r < 4; r++)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 4),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            for (final (digit, letters) in keys.sublist(r * 3, r * 3 + 3))
              InkWell(
                customBorder: const CircleBorder(),
                onTap: () => setState(() => _typed = (_typed + digit).length > 16 ? _typed : _typed + digit),
                child: SizedBox(
                  width: 76,
                  height: 64,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(digit, style: const TextStyle(color: Colors.white, fontSize: 30)),
                    if (letters.isNotEmpty)
                      Text(letters, style: const TextStyle(color: Color(0xFF8C97A5), fontSize: 11, letterSpacing: 1.5)),
                  ]),
                ),
              ),
          ]),
        ),
    ]);
  }
}

/// The caller's first letter on a coloured circle, like a contact without a photo.
class _Avatar extends StatelessWidget {
  const _Avatar(this.name, {required this.size});
  final String name;
  final double size;

  static const _colors = [Color(0xFF5B7FBF), Color(0xFF3E9E8F), Color(0xFFB86B3E), Color(0xFF8A62B8), Color(0xFFC25478)];

  @override
  Widget build(BuildContext context) {
    final letter = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: _colors[name.trim().length % _colors.length], shape: BoxShape.circle),
      child: Text(letter, style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w500)),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({super.key, required this.color, required this.icon, required this.onTap, this.label});
  final Color color;
  final IconData icon;
  final String? label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          elevation: 4,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(width: 72, height: 72, child: Icon(icon, color: Colors.white, size: 32)),
          ),
        ),
        if (label != null) ...[
          const SizedBox(height: 10),
          Text(label!, style: const TextStyle(color: Colors.white, fontSize: 15)),
        ],
      ]);
}

/// A round in-call button (Mute, Speaker…): white when on. Without [onTap] it is greyed out.
class _Toggle extends StatelessWidget {
  const _Toggle({required this.icon, required this.label, this.on = false, this.onTap});
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : 0.4,
      child: SizedBox(
        width: 84,
        child: Column(children: [
          Material(
            color: on ? Colors.white : const Color(0x1FFFFFFF),
            shape: const CircleBorder(),
            child: InkWell(
              key: Key('call-$label'),
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: SizedBox(width: 64, height: 64, child: Icon(icon, color: on ? const Color(0xFF141C27) : Colors.white, size: 28)),
            ),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(color: Color(0xFFD5DCE4), fontSize: 13)),
        ]),
      ),
    );
  }
}

/// A small icon and label above the Answer / Decline buttons.
class _Extra extends StatelessWidget {
  const _Extra({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Column(children: [
        Icon(icon, color: const Color(0xFFB8C2CF), size: 22),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: Color(0xFFB8C2CF), fontSize: 13)),
      ]);
}
