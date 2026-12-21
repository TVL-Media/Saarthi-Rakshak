import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/api_client.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../sos/sos_active_screen.dart';

const _reasonText = {
  'stopped': 'You haven’t moved for a few minutes.',
  'off_route': 'You seem to be off your route.',
  'late': 'You are later than planned.',
};

/// "Are you safe?" (design frame 11). Shown over any screen, with a loud alert from the engine.
/// No answer in time → the server tells your guardians (not a full SOS).
class CheckinScreen extends StatefulWidget {
  const CheckinScreen({
    super.key,
    required this.checkinId,
    required this.reason,
    required this.journeyId,
    this.preview = false,
  });
  final String? checkinId;
  final String reason;
  final String? journeyId;

  /// "Preview check-in": shows what it looks like; nothing is sent.
  final bool preview;

  @override
  State<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends State<CheckinScreen> {
  late final int _total;
  late int _left;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final minutes = AppScope.read(context).me?.rule('checkin.reply_wait_minutes', 2) ?? 2;
    _total = minutes * 60;
    _left = _total;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_left > 0) setState(() => _left--);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _answer(String answer) async {
    final state = AppScope.read(context);
    if (widget.preview) {
      // Never told to the engine: it would keep the real check-ins quiet for minutes.
      state.checkinAlert.value = null;
      Navigator.of(context).pop();
      return;
    }
    final pause = state.me?.rule('checkin.traffic_pause_minutes', 10) ?? 10;
    setState(() => _busy = true);
    if (answer == 'sos') {
      // The SOS starts first: it never waits for the server to take the answer.
      final nav = Navigator.of(context);
      final sosId = state.newId();
      await state.engine.startSos(sosId: sosId, trigger: 'checkin', journeyId: widget.journeyId, noInternetSmsAfterSeconds: 10);
      state.engine.checkinAnswered(widget.reason, answer, pauseMinutes: pause).ignore();
      if (widget.checkinId != null) state.api.answerCheckin(widget.checkinId!, answer).ignore();
      state.checkinAlert.value = null;
      if (mounted) nav.pushReplacement(MaterialPageRoute(builder: (_) => SosActiveScreen(sosId: sosId)));
      return;
    }
    try {
      await state.engine.checkinAnswered(widget.reason, answer, pauseMinutes: pause);
      if (widget.checkinId != null) {
        await state.api.answerCheckin(widget.checkinId!, answer);
      }
    } on ApiException catch (e) {
      // Offline: the engine keeps the answer locally; tell the user anyway.
      if (!e.isOffline && mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
    if (!mounted) return;
    state.checkinAlert.value = null;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final mm = (_left ~/ 60).toString();
    final ss = (_left % 60).toString().padLeft(2, '0');
    return PopScope(
      canPop: widget.preview,
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                if (widget.preview)
                  IconButton(
                    padding: EdgeInsets.zero,
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                      child: const Icon(Icons.arrow_back, size: 22),
                    ),
                  ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Are you safe?', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                ),
              ]),
              const SizedBox(height: 12),
              Text(
                  widget.preview
                      ? 'PREVIEW: nothing is sent. ${_reasonText[widget.reason] ?? ''}'
                      : '${_reasonText[widget.reason] ?? 'Please confirm.'} If you do not answer, your guardians will be told.',
                  style: const TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
              const Spacer(),
              Center(
                child: SizedBox(
                  width: 260,
                  height: 260,
                  child: Stack(alignment: Alignment.center, children: [
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: _left / _total,
                        strokeWidth: 12,
                        strokeCap: StrokeCap.round,
                        color: AppColors.red,
                        backgroundColor: const Color(0xFFEBDDDD),
                      ),
                    ),
                    Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('$mm:$ss', style: const TextStyle(fontSize: 64, fontWeight: FontWeight.w700, letterSpacing: -1)),
                      const Text('left to answer', style: TextStyle(fontSize: 18, color: AppColors.muted)),
                    ]),
                  ]),
                ),
              ),
              const Spacer(),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.green),
                onPressed: _busy ? null : () => _answer('fine'),
                child: const Text('I’m safe'),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : () => _answer('sos'),
                child: const Text('I need help'),
              ),
              const SizedBox(height: 12),
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _busy ? null : () => _answer('traffic_pause'),
                  child: const SizedBox(height: 54, child: Center(child: Text('Running late', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
