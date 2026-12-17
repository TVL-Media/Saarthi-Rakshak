import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config.dart';
import '../../state/app_state.dart';
import '../../theme.dart';

/// First launch only: the splash ("Open the app") and the three onboarding pages
/// (design 01-splash, 02..04-welcome). The design shows no "24/7" claim and neither do we:
/// Phase 1 must never be presented as 24/7 monitoring.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _Page {
  const _Page(this.title, this.text, this.photo);
  final String title;
  final String text;
  final String photo;
}

const _pages = [
  _Page('Travel with a guardian', 'People you trust can follow your journey until you arrive.', 'assets/images/onb_photo1.jpg'),
  _Page('Know your route first', 'Compare routes and see safety reports before you leave.', 'assets/images/onb_photo2.jpg'),
  _Page('Help in one hold', 'Hold SOS for 1 second. Your guardians get your live location.', 'assets/images/onb_photo1.jpg'),
];

class _WelcomeScreenState extends State<WelcomeScreen> {
  /// 0 = splash, 1..3 = onboarding pages.
  int _step = 0;

  void _finish({bool signUp = false}) {
    final state = AppScope.read(context);
    state.preferSignUp = signUp;
    state.markWelcomeSeen();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.navyDeep,
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: _step == 0
              ? _Splash(key: const ValueKey('splash'), onOpen: () => setState(() => _step = 1))
              : _Onboarding(
                  key: ValueKey(_step),
                  page: _pages[_step - 1],
                  index: _step - 1,
                  onSkip: () => _finish(),
                  onNext: () => setState(() => _step++),
                  onGetStarted: () => _finish(signUp: true),
                  onLogin: () => _finish(),
                ),
        ),
      ),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0F203A), Color(0xFF0A182A), Color(0xFF07121F)],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
          child: Column(
            children: [
              const Spacer(flex: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(30),
                child: Image.asset('assets/images/logo.png', width: 112, height: 112, fit: BoxFit.cover),
              ),
              const SizedBox(height: 28),
              const Text('Sarthi Rakshak',
                  style: TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
              const SizedBox(height: 8),
              const Text('हर सफर में, एक रक्षक', style: TextStyle(color: Colors.white, fontSize: 22)),
              const SizedBox(height: 10),
              const Text('In every journey, a guardian', style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 17)),
              const Spacer(flex: 6),
              const Text(
                AppConfig.notMonitoring,
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0x80FFFFFF), fontSize: 12.5, height: 1.35),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: onOpen, child: const Text('Open the app')),
            ],
          ),
        ),
      ),
    );
  }
}

class _Onboarding extends StatelessWidget {
  const _Onboarding({
    super.key,
    required this.page,
    required this.index,
    required this.onSkip,
    required this.onNext,
    required this.onGetStarted,
    required this.onLogin,
  });

  final _Page page;
  final int index;
  final VoidCallback onSkip;
  final VoidCallback onNext;
  final VoidCallback onGetStarted;
  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    final last = index == _pages.length - 1;
    const dark = Color(0xFF12223D);
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: AppColors.navyDeep),
        // The photo fills the top and melts into the dark navy.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: AspectRatio(
            aspectRatio: 780 / 1260,
            child: Image.asset(page.photo, fit: BoxFit.cover, alignment: Alignment.topCenter),
          ),
        ),
        const Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.0, 0.45, 0.72, 0.86],
                colors: [Color(0x00071220), Color(0x00071220), Color(0xE607121F), AppColors.navyDeep],
              ),
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Spacer(),
                Text(page.title,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700, height: 1.1, letterSpacing: -0.7)),
                const SizedBox(height: 12),
                Text(page.text, style: const TextStyle(color: Color(0xE6FFFFFF), fontSize: 17, height: 1.35)),
                const SizedBox(height: 22),
                Row(children: [
                  for (var i = 0; i < _pages.length; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.only(right: 6),
                      width: i == index ? 30 : 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: i == index ? Colors.white : const Color(0x66FFFFFF),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                ]),
                const SizedBox(height: 22),
                if (!last)
                  Row(children: [
                    Expanded(
                      child: FilledButton(
                        key: const Key('skip'),
                        style: FilledButton.styleFrom(backgroundColor: dark),
                        onPressed: onSkip,
                        child: const Text('Skip'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: FilledButton(key: const Key('next'), onPressed: onNext, child: const Text('Next'))),
                  ])
                else ...[
                  FilledButton(key: const Key('get-started'), onPressed: onGetStarted, child: const Text('Get started')),
                  const SizedBox(height: 12),
                  FilledButton(
                    key: const Key('welcome-login'),
                    style: FilledButton.styleFrom(backgroundColor: dark),
                    onPressed: onLogin,
                    child: const Text('Log in'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
