import 'package:flutter/material.dart';

import '../../api/models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// "Journey Completed!" (design frame 12, without the safety score).
class JourneyCompleteScreen extends StatelessWidget {
  const JourneyCompleteScreen({super.key, required this.journey});
  final Journey journey;

  @override
  Widget build(BuildContext context) {
    final minutes = (journey.endedAt ?? DateTime.now()).difference(journey.startedAt).inMinutes;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Spacer(flex: 3),
            Center(
              child: Container(
                width: 104,
                height: 104,
                decoration: BoxDecoration(color: AppColors.greenSoft, borderRadius: BorderRadius.circular(32)),
                child: const Icon(Icons.check, size: 44, color: AppColors.green),
              ),
            ),
            const SizedBox(height: 24),
            const Text('Journey completed',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
            const SizedBox(height: 12),
            Text('You reached ${journey.destination.label}. Your guardians were told you are safe.',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, color: AppColors.muted, height: 1.35)),
            const Spacer(flex: 4),
            AppCard(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: IntrinsicHeight(
                child: Row(children: [
                  _Stat(value: '$minutes min', label: 'Time'),
                  const VerticalDivider(width: 1, color: AppColors.line),
                  const _Stat(value: 'Told', label: 'Guardians'),
                ]),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst), child: const Text('Back to home')),
          ]),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(children: [
          Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 15, color: AppColors.muted)),
        ]),
      );
}
