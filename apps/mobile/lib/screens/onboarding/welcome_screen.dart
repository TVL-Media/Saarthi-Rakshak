import 'dart:async';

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
  const _Page(this.title, this.text, this.photo, this.cardIcon, this.cardTitle, this.cardText);
  final String title;
  final String text;
  final String photo;
  final IconData cardIcon;
  final String cardTitle;
  final String cardText;
}

const _pages = [
  _Page('Hold for one second. Your people know.', 'Your guardians get your live location the moment you ask for help.', 'assets/photos/circle.jpg',
      Icons.notifications_active_outlined, 'Your guardians get it', 'Your live location, by app and SMS'),
  _Page('Someone rides home with you.', 'Miss a check-in or leave the route, and your guardians are told.', 'assets/photos/auto.jpg',
      Icons.route_outlined, 'On your way', 'Your guardians follow each check-in'),
  _Page('Know who can help nearby.', 'Find open places, and keep evidence that only you can open.', 'assets/photos/police.jpg',
      Icons.location_on_outlined, 'Help is on the map', 'Police, hospitals and checked Rakshaks near you'),
];

class _WelcomeScreenState extends State<WelcomeScreen> {
  /// 0 = splash, 1..3 = onboarding pages.
  int _step = 0;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    // The splash moves on by itself (design: no button), or on a tap.
    _auto = Timer(const Duration(milliseconds: 2400), _open);
  }

  @override
  void dispose() {
    _auto?.cancel();
    super.dispose();
  }

  void _open() {
    _auto?.cancel();
    if (mounted && _step == 0) setState(() => _step = 1);
  }

  void _finish({bool signUp = false}) {
    final state = AppScope.read(context);
    state.preferSignUp = signUp;
    state.markWelcomeSeen();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _step == 0 ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: _step == 0 ? AppColors.navyDeep : Colors.white,
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: _step == 0
              ? _Splash(key: const ValueKey('splash'), onOpen: _open)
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

/// Splash (design 001): the night street, the logo and the name at the bottom left.
class _Splash extends StatelessWidget {
  const _Splash({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpen,
      child: Stack(fit: StackFit.expand, children: [
        Image.asset('assets/photos/night.jpg', fit: BoxFit.cover, alignment: Alignment.topCenter),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.0, 0.5, 1],
              colors: [Color(0x66000000), Color(0x33000000), Color(0xE6000000)],
            ),
          ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 36),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Spacer(),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset('assets/images/logo.png', width: 64, height: 64, fit: BoxFit.cover),
              ),
              const SizedBox(height: 18),
              const Text('Sarthi Rakshak',
                  style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -0.6, height: 1.1)),
              const SizedBox(height: 6),
              const Text('In every journey, a guardian', style: TextStyle(color: Color(0xE6FFFFFF), fontSize: 17)),
              const SizedBox(height: 4),
              const Text('हर सफर में, एक रक्षक', style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 15)),
              const SizedBox(height: 22),
              const Text(
                AppConfig.notMonitoring,
                style: TextStyle(color: Color(0x99FFFFFF), fontSize: 12.5, height: 1.35),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Onboarding (designs 002 to 004): a photo on top with a white card, then the words and the button.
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
    final top = MediaQuery.paddingOf(context).top;
    return Column(children: [
      Expanded(
        flex: 11,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(32)),
          child: Stack(fit: StackFit.expand, children: [
            Image.asset(page.photo, fit: BoxFit.cover, alignment: const Alignment(0, -0.4)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0, 0.25], colors: [Color(0x66000000), Color(0x00000000)]),
              ),
            ),
            Positioned(
              top: top + 14,
              left: 20,
              right: 20,
              child: Row(children: [
                for (var i = 0; i < _pages.length; i++)
                  Expanded(
                    child: Container(
                      height: 3,
                      margin: EdgeInsets.only(right: i == _pages.length - 1 ? 0 : 6),
                      decoration: BoxDecoration(color: i <= index ? Colors.white : const Color(0x80FFFFFF), borderRadius: BorderRadius.circular(2)),
                    ),
                  ),
                const SizedBox(width: 16),
                if (!last)
                  GestureDetector(
                    key: const Key('skip'),
                    onTap: onSkip,
                    behavior: HitTestBehavior.opaque,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text('Skip', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                    ),
                  ),
              ]),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                child: Row(children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(color: AppColors.redSoft, shape: BoxShape.circle),
                    child: Icon(page.cardIcon, color: AppColors.red, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(page.cardTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      Text(page.cardText, style: const TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.3)),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
      Expanded(
        flex: 9,
        child: Padding(
          padding: EdgeInsets.fromLTRB(22, 22, 22, MediaQuery.paddingOf(context).bottom + 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(page.title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.2, letterSpacing: -0.4)),
            const SizedBox(height: 10),
            Text(page.text, style: const TextStyle(fontSize: 16.5, color: AppColors.muted, height: 1.4)),
            const Spacer(),
            if (!last)
              FilledButton(key: const Key('next'), onPressed: onNext, child: const Text('Continue'))
            else ...[
              FilledButton(key: const Key('get-started'), onPressed: onGetStarted, child: const Text('Get started')),
              const SizedBox(height: 4),
              TextButton(
                key: const Key('welcome-login'),
                style: TextButton.styleFrom(foregroundColor: AppColors.ink, minimumSize: const Size.fromHeight(48)),
                onPressed: onLogin,
                child: const Text('I already have an account'),
              ),
            ],
          ]),
        ),
      ),
    ]);
  }
}
