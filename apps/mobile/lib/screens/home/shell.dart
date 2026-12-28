import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/app_state.dart';
import '../../theme.dart';
import '../guardians/guardians_screen.dart';
import '../history/history_screen.dart';
import '../sos/sos_active_screen.dart';
import '../sos/sos_countdown_screen.dart';
import '../journey/start_journey_screen.dart';
import 'home_screen.dart';
import 'profile_tab.dart';
import '../../widgets/journey_bar.dart' show sosScreensOpen;

/// Tabs: Home · History · SOS (hold) · Guardians · Settings (design: bottom bar with the red SOS).
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(onOpenTab: (i) => setState(() => _tab = i)),
      StartJourneyScreen(embedded: true, onMyJourneys: () => setState(() => _tab = 5)),
      const SizedBox.shrink(),
      const GuardiansScreen(),
      const ProfileTab(),
      HistoryScreen(standalone: false, onBack: () => setState(() => _tab = 1)),
    ];
    // Back on another tab goes to Home first. On Home, Back must be pressed twice (within 2 s) to
    // leave the app, so a single accidental press never closes it.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_tab != 0) {
          setState(() => _tab = 0);
          return;
        }
        final now = DateTime.now();
        if (_backAt != null && now.difference(_backAt!) < const Duration(seconds: 2)) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          SystemNavigator.pop();
          return;
        }
        _backAt = now;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Press back again to exit'), duration: Duration(seconds: 2)));
      },
      child: _scaffold(pages),
    );
  }

  /// When Back was last pressed on Home.
  DateTime? _backAt;

  Widget _scaffold(List<Widget> pages) {
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      // Fixed height: the bar never grows over the page. The red SOS rises above the white bar
      // inside this area, so all of it can be pressed.
      bottomNavigationBar: SizedBox(
        height: _navHeight + MediaQuery.paddingOf(context).bottom,
        child: Stack(
          alignment: Alignment.topCenter,
          children: [
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: _barHeight + MediaQuery.paddingOf(context).bottom,
              child: Container(
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                  boxShadow: [BoxShadow(color: AppColors.navy.withValues(alpha: 0.08), blurRadius: 24, offset: const Offset(0, -6))],
                ),
                child: Row(
                  children: [
                    _NavItem(icon: Icons.home_outlined, active: Icons.home_rounded, label: 'Home', selected: _tab == 0, onTap: () => setState(() => _tab = 0)),
                    _NavItem(icon: Icons.route_outlined, active: Icons.route_outlined, label: 'Journey', selected: _tab == 1 || _tab == 5, onTap: () => setState(() => _tab = 1)),
                    const Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: 10),
                          child: Text('Hold 1 sec', maxLines: 1, style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                        ),
                      ),
                    ),
                    _NavItem(icon: Icons.group_outlined, active: Icons.group, label: 'Guardians', selected: _tab == 3, onTap: () => setState(() => _tab = 3)),
                    _NavItem(icon: Icons.person_outline, active: Icons.person, label: 'Profile', selected: _tab == 4, onTap: () => setState(() => _tab = 4)),
                  ],
                ),
              ),
            ),
            const Positioned(top: 0, child: SosHoldButton(size: _sosSize)),
          ],
        ),
      ),
    );
  }
}

const double _barHeight = 78;
const double _sosSize = 64;
const double _navHeight = _barHeight + 28; // bar + how far the SOS rises above it

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.active, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final IconData active;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.redDark : const Color(0xFF5E6C80);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        // Icons and labels sit on the same lines as the "Hold 1 sec" label in the middle.
        child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          Icon(selected ? active : icon, color: color, size: 27),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, style: TextStyle(color: color, fontSize: 13.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w400)),
          const SizedBox(height: 10),
        ]),
      ),
    );
  }
}

/// The red SOS button: hold for 1 second (avoids accidental presses), then the countdown opens.
class SosHoldButton extends StatefulWidget {
  const SosHoldButton({super.key, this.size = 66, this.journeyId});
  final double size;
  final String? journeyId;

  @override
  State<SosHoldButton> createState() => _SosHoldButtonState();
}

class _SosHoldButtonState extends State<SosHoldButton> with SingleTickerProviderStateMixin {
  late final _hold = AnimationController(vsync: this, duration: const Duration(seconds: 1))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _fire();
    });

  @override
  void dispose() {
    _hold.dispose();
    super.dispose();
  }

  bool _fired = false;

  void _fire() {
    _fired = true;
    HapticFeedback.heavyImpact();
    _hold.reset();
    openSos(context, trigger: 'button', journeyId: widget.journeyId);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) {
        _fired = false;
        _hold.forward(from: 0);
      },
      onTapUp: (_) {
        // The hold already opened the SOS: letting go is not a short tap.
        if (_fired) return;
        if (_hold.value < 1) {
          _hold.reverse();
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(const SnackBar(content: Text('Hold the SOS button for 1 second')));
        }
      },
      onTapCancel: () {
        if (!_fired) _hold.reverse();
      },
      child: Semantics(
        button: true,
        label: 'SOS. Hold for one second.',
        child: AnimatedBuilder(
          animation: _hold,
          builder: (_, _) => Stack(alignment: Alignment.center, children: [
            Container(
              width: widget.size + 18,
              height: widget.size + 18,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            ),
            Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                gradient: const RadialGradient(center: Alignment(-0.3, -0.4), radius: 0.9, colors: [Color(0xFFF0415A), AppColors.red]),
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: AppColors.red.withValues(alpha: 0.35), blurRadius: 14, offset: const Offset(0, 4))],
              ),
              alignment: Alignment.center,
              child: Text('SOS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: widget.size * 0.34)),
            ),
            // While held, a red ring fills all the way round the button (on top, so it shows).
            IgnorePointer(
              child: SizedBox(
                width: widget.size + 10,
                height: widget.size + 10,
                child: CircularProgressIndicator(
                  key: const Key('sos-hold-ring'),
                  value: _hold.value,
                  strokeWidth: 5,
                  strokeCap: StrokeCap.round,
                  color: AppColors.redDark,
                  backgroundColor: Colors.transparent,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Opens the SOS countdown — or the running SOS, if there is one (never a second SOS).
void openSos(BuildContext context,
    {required String trigger, String? journeyId, bool? quiet, int? seconds, String? heightM}) {
  final state = AppScope.read(context);
  final running = state.engineState.sosId;
  // Already on screen (for example the notification was tapped again): never a second copy.
  if (running != null && sosScreensOpen.value > 0) return;
  unawaited(Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => running != null
        ? SosActiveScreen(sosId: running)
        : SosCountdownScreen(
            trigger: trigger,
            journeyId: journeyId ?? state.engineState.journeyId,
            quiet: quiet,
            seconds: seconds,
            heightM: heightM,
          ),
  )));
}
