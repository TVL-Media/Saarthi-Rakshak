import 'package:flutter/material.dart';

import '../main.dart' show navigatorKey;
import '../screens/journey/journey_on_screen.dart';
import '../screens/sos/sos_active_screen.dart';
import '../state/app_state.dart';
import '../theme.dart';

/// How many SOS screens / journey screens are open now. The top bar hides itself while the screen it
/// would open is already on screen.
final ValueNotifier<int> sosScreensOpen = ValueNotifier(0);
final ValueNotifier<int> journeyScreensOpen = ValueNotifier(0);

/// Counts a screen as open for as long as [State] lives. Call from initState / dispose.
void countScreen(ValueNotifier<int> counter, int by) {
  WidgetsBinding.instance.addPostFrameCallback((_) => counter.value += by);
}

/// A small bar at the top of the app, on every page, while an SOS or a journey is running. It
/// reminds the user and opens the running SOS / journey. The SOS wins when both run.
class ActivityBar extends StatelessWidget {
  const ActivityBar({super.key, required this.child});

  /// The whole app (the navigator): the bar sits above it and the pages start below the bar.
  final Widget child;

  /// Whether the bar is showing (the app then moves its pages down by the bar's height).
  static bool shows(AppState state, int sosScreens, int journeyScreens) {
    if (state.stage != Stage.home) return false;
    final e = state.engineState;
    if (e.sosId != null) return sosScreens == 0;
    return e.journeyId != null && journeyScreens == 0;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final engine = state.engineState;
    final sos = engine.sosId;
    final journey = engine.journeyId;
    return ValueListenableBuilder<int>(
      valueListenable: sosScreensOpen,
      builder: (context, sosScreens, _) => ValueListenableBuilder<int>(
        valueListenable: journeyScreensOpen,
        builder: (context, journeyScreens, _) {
          final on = shows(state, sosScreens, journeyScreens);
          // One fixed tree, so the navigator below never loses its pages when the bar comes and goes.
          return Column(children: [
            if (on) _bar(context, sos, journey) else const SizedBox.shrink(),
            Expanded(child: MediaQuery.removePadding(context: context, removeTop: on, child: child)),
          ]);
        },
      ),
    );
  }

  Widget _bar(BuildContext context, String? sos, String? journey) {
          final isSos = sos != null;
          return Material(
            color: isSos ? AppColors.red : AppColors.navy,
            child: InkWell(
              key: Key(isSos ? 'sos-bar' : 'journey-bar'),
              onTap: () => navigatorKey.currentState?.push(MaterialPageRoute(
                  fullscreenDialog: isSos,
                  builder: (_) => isSos ? SosActiveScreen(sosId: sos) : JourneyOnScreen(journeyId: journey!))),
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, MediaQuery.paddingOf(context).top + 2, 12, 0),
                child: SizedBox(
                  height: 38,
                  child: Row(children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: isSos ? Colors.white : const Color(0xFF3DDC84), shape: BoxShape.circle)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(isSos ? 'SOS is live' : 'Journey on',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
                    ),
                    const Text('Open', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                    const Icon(Icons.chevron_right, color: Colors.white70, size: 20),
                  ]),
                ),
              ),
            ),
          );
  }
}
