import 'package:flutter/material.dart';

import '../screens/journey/journey_on_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// A small bar above the bottom menu while a journey is on: it reminds the user and opens the journey.
/// It is not shown during an SOS (the SOS screen takes over).
class JourneyMiniBar extends StatelessWidget {
  const JourneyMiniBar({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.of(context).engineState;
    final id = engine.journeyId;
    if (id == null || engine.sosId != null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: AppColors.navy,
        borderRadius: BorderRadius.circular(14),
        elevation: 3,
        child: InkWell(
          key: const Key('journey-bar'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => JourneyOnScreen(journeyId: id))),
          child: SizedBox(
            height: 42,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(children: [
                Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFF3DDC84), shape: BoxShape.circle)),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('Journey on',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const Text('Open', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(width: 2),
                const Icon(Icons.chevron_right, color: Colors.white70, size: 20),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
