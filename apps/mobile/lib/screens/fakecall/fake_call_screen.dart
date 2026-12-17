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
            if (mounted) showInfo(context, 'Your phone will ring in ${_delay >= 60 ? '${_delay ~/ 60} min' : '$_delay seconds'}. You can leave the app.');
          },
          onError: (_) {
            if (mounted) showInfo(context, 'Could not start the fake call. Please try again.');
          },
        );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Fake call')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('Get a realistic incoming call to help you leave. It does not call anyone.',
                  style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
              const FormLabel('Caller name'),
              TextField(
                controller: _caller,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(hintText: 'Caller name'),
              ),
              const FormLabel('Call me in'),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (value, label) in const [(5, '5 sec'), (30, '30 sec'), (60, '1 min'), (300, '5 min')])
                  PillChoice(key: Key('delay-$value'), label: label, selected: _delay == value, onSelected: (_) => setState(() => _delay = value)),
              ]),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: FilledButton(onPressed: _start, child: const Text('Start fake call')),
          ),
        ]),
      );
}

/// Opens the ringing call screen (from the Fake Call screen, or a fake call notification).
Future<void> openFakeCall(BuildContext context, String caller, {bool answered = false}) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => IncomingCallScreen(caller: caller, answered: answered),
    ));

/// Full-screen ringing call; Answer shows a call in progress.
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

  @override
  Widget build(BuildContext context) {
    final time = '${(_seconds ~/ 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}';
    return Scaffold(
      backgroundColor: AppColors.navyDeep,
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppColors.navy, AppColors.navyDeep])),
        child: SafeArea(
          child: Column(children: [
            const SizedBox(height: 56),
            Container(
              width: 128,
              height: 128,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Color(0xFF8A2434), shape: BoxShape.circle),
              child: Text(widget.caller.trim().isEmpty ? '?' : widget.caller.trim()[0].toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 58, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 22),
            Text(widget.caller, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(_answered ? time : 'Incoming call', style: const TextStyle(color: Colors.white70, fontSize: 19)),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(48, 0, 48, 48),
              child: Row(
                mainAxisAlignment: _answered ? MainAxisAlignment.center : MainAxisAlignment.spaceEvenly,
                children: [
                  _CallButton(color: AppColors.red, icon: Icons.close, label: _answered ? 'End call' : 'Decline', onTap: _hangUp),
                  if (!_answered) _CallButton(color: const Color(0xFF1B9A5E), icon: Icons.call, label: 'Answer', onTap: _answer),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CallButton extends StatelessWidget {
  const _CallButton({required this.color, required this.icon, required this.label, required this.onTap});
  final Color color;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Column(children: [
        InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: CircleAvatar(radius: 44, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 40)),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 17)),
      ]);
}
