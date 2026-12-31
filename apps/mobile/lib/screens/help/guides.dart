import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../theme.dart';
import '../../widgets/common.dart';

/// One short safety guide ("Two minutes that help").
class Guide {
  const Guide({required this.id, required this.photo, required this.title, required this.meta, required this.intro, required this.steps});
  final String id;
  final String photo;
  final String title;

  /// e.g. "2 min read".
  final String meta;
  final String intro;
  final List<(String, String)> steps;
}

const guides = <Guide>[
  Guide(
    id: 'follow',
    photo: 'assets/photos/street.jpg',
    title: 'If someone follows you',
    meta: '2 min read',
    intro: 'Stay calm and keep moving. You do not have to talk to the person or prove anything.',
    steps: [
      ('Check once, calmly', 'Cross the road or change direction once or twice. If the same person stays behind you, treat it as real.'),
      ('Walk towards people and light', 'Go to a shop, petrol pump, chai stall, metro station, hospital or police booth. Avoid empty lanes, parks and shortcuts.'),
      ('Tell your guardians', 'Hold the SOS button for 1 second if you feel unsafe. Your guardians get your live location by SMS.'),
      ('Call 112', 'Tap Call 112 and say where you are. Stay on the line and keep walking to a busy place.'),
      ('Do not lead them home', 'If you are alone, do not go to your door. Wait in a public place for a guardian or the police.'),
      ('Look expected', 'Use Fake call so it sounds like someone is waiting for you. Speak loudly and say where you are.'),
    ],
  ),
  Guide(
    id: 'cab',
    photo: 'assets/photos/taxi.jpg',
    title: 'Check the door of a cab',
    meta: '1 min read',
    intro: 'A quick check before the cab moves can save you a lot of worry.',
    steps: [
      ('Match the booking', 'Check that the number plate, car and driver match your booking before you get in.'),
      ('Start a journey', 'Start a journey in Sarthi Rakshak so your guardians can follow your live map until you arrive.'),
      ('Test the rear door', 'Sit where you can reach the door. Before the cab moves, open and close the rear door from inside. Make sure the child lock is off.'),
      ('Keep your phone ready', 'Keep your phone charged with location on. Do not let the battery run low on the way.'),
      ('If the route looks wrong', 'Say you want to stop at a busy, well lit place. Hold the SOS button if you feel unsafe.'),
    ],
  ),
  Guide(
    id: 'night',
    photo: 'assets/photos/platform.jpg',
    title: 'Waiting alone at night',
    meta: '2 min read',
    intro: 'Choose where you wait. A good spot matters more than anything else.',
    steps: [
      ('Pick a bright, busy spot', 'Stand near a guard, a shop, a ticket counter or a CCTV camera. On a metro platform, stay near the guard room.'),
      ('Stay aware', 'Keep one earphone out and your bag in front of you. Do not wait in empty corners or dark lanes.'),
      ('Share your journey', 'Start a journey so your guardians know where you are and when you should arrive.'),
      ('Book from a lit spot', 'Book your cab or auto while you are standing in a lit, busy place. Check the plate before you get in.'),
      ('If someone bothers you', 'Move towards staff or a crowd. Call 112 or the women helpline 1091. Hold the SOS button if you feel unsafe.'),
    ],
  ),
];

/// "All guides": the list of short guides.
class GuidesScreen extends StatelessWidget {
  const GuidesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Two minutes that help')),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 24), children: [
          for (final g in guides)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: SizedBox(
                height: 170,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Stack(fit: StackFit.expand, children: [
                    Image.asset(g.photo, fit: BoxFit.cover),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, stops: [0.3, 1], colors: [Color(0x00000000), Color(0xD9000000)]),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: 14,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                        _MetaPill(g.meta),
                        const SizedBox(height: 8),
                        Text(g.title, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: Key('guide-${g.id}'),
                        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => GuideScreen(g))),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
        ]),
      );
}

class _MetaPill extends StatelessWidget {
  const _MetaPill(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.ink)),
      );
}

/// Pages behind the Home "Stay safe, wherever you are" tiles that have no guide above
/// (Night safety and Cabs use the "night" and "cab" guides). Not listed under "All guides".
const topicGuides = <Guide>[
  Guide(
    id: 'travel',
    photo: 'assets/photos/metro.jpg',
    title: 'Travelling by metro or bus',
    meta: '1 min read',
    intro: 'Plan the trip before you leave and keep your guardians in the loop.',
    steps: [
      ('Start a journey', 'Choose public transport in Sarthi Rakshak. Your guardians can follow your live map until you arrive.'),
      ('Sit where it is busy', 'Choose a coach or seat near staff, the driver or other families. Many metro trains have a coach for women.'),
      ('Know your stop', 'Keep the stop before yours in mind, so you are ready to get off and not rushed.'),
      ('Keep your phone ready', 'Keep location on and the battery charged for the whole trip.'),
      ('If someone bothers you', 'Move towards staff or other passengers and speak up. Hold the SOS button if you feel unsafe, or call 112.'),
    ],
  ),
  Guide(
    id: 'walk',
    photo: 'assets/photos/walk.jpg',
    title: 'Walking alone',
    meta: '1 min read',
    intro: 'Walk with purpose and keep your people informed.',
    steps: [
      ('Start a walking journey', 'Your guardians can follow your live map, and are told if you stop too long or leave the route.'),
      ('Choose lit, busy roads', 'Take the main road even if it is longer. Avoid shortcuts through parks, empty lanes and building sites.'),
      ('Stay aware', 'Keep one earphone out and your phone in your hand, not deep in a bag.'),
      ('Use Fake call', 'If you feel uneasy, a call makes it look like someone is waiting for you.'),
      ('If someone follows you', 'Walk to a shop or a crowd and hold the SOS button. See the guide "If someone follows you".'),
    ],
  ),
  Guide(
    id: 'safe_places',
    photo: 'assets/photos/cafe.jpg',
    title: 'Finding a safe place',
    meta: '1 min read',
    intro: 'If you feel unsafe, go where there are people, light and staff.',
    steps: [
      ('Good places to go', 'A police booth, hospital, petrol pump, metro station, hotel reception, or a big shop or restaurant that is open.'),
      ('Ask staff for help', 'Tell a guard or the person at the counter that you need help and want to wait there.'),
      ('Tell your guardians', 'Hold the SOS button for 1 second. Your guardians get your live location.'),
      ('Wait inside', 'Stay there until a guardian or the police comes. Do not go back out alone.'),
    ],
  ),
  Guide(
    id: 'emergency',
    photo: 'assets/photos/ambulance.jpg',
    title: 'In an emergency',
    meta: '1 min read',
    intro: 'Call for help first. Then let your guardians know.',
    steps: [
      ('Call 112', '112 works for police, fire and ambulance across India. Say where you are and what happened.'),
      ('Hold the SOS button', 'Hold SOS for 1 second. Your guardians get your live location.'),
      ('Other helplines', 'Ambulance 108, women helpline 1091, child helpline 1098.'),
      ('Stay where help can find you', 'If it is safe, stay near a landmark or a lit, busy place and keep your phone on.'),
    ],
  ),
];

/// A guide by id, from [guides] or [topicGuides].
Guide guideById(String id) => [...guides, ...topicGuides].firstWhere((g) => g.id == id);

/// A button shown on a guide page above "Call 112", e.g. "Start a cab journey".
class GuideAction {
  const GuideAction(this.label, this.icon, this.onPressed);
  final String label;
  final IconData icon;
  final VoidCallback onPressed;
}

/// One guide: photo, a short intro and numbered steps (and an optional [action] button).
class GuideScreen extends StatelessWidget {
  const GuideScreen(this.guide, {super.key, this.action});
  final Guide guide;
  final GuideAction? action;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(guide.meta)),
        body: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 28), children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: AspectRatio(aspectRatio: 16 / 9, child: Image.asset(guide.photo, fit: BoxFit.cover)),
          ),
          const SizedBox(height: 16),
          Text(guide.title, key: const Key('guide-title'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
          const SizedBox(height: 6),
          Text(guide.intro, style: const TextStyle(fontSize: 15, color: AppColors.muted, height: 1.4)),
          const SizedBox(height: 16),
          for (final (i, s) in guide.steps.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: AppColors.redSoft, shape: BoxShape.circle),
                    child: Text('${i + 1}', style: const TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 13.5)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.$1, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 3),
                      Text(s.$2, style: const TextStyle(fontSize: 14, color: AppColors.muted, height: 1.4)),
                    ]),
                  ),
                ]),
              ),
            ),
          const SizedBox(height: 6),
          if (action != null) ...[
            SizedBox(
              height: 50,
              child: FilledButton.icon(
                key: const Key('guide-action'),
                onPressed: action!.onPressed,
                icon: Icon(action!.icon, size: 20),
                label: Text(action!.label),
              ),
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            height: 50,
            child: ElevatedButton.icon(
              key: const Key('guide-call-112'),
              onPressed: () => launchUrl(Uri(scheme: 'tel', path: '112')),
              icon: const Icon(Icons.call, size: 20),
              label: const Text('Call 112'),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Sarthi Rakshak alerts your guardians and helps you call 112. It is not a 24/7 monitoring service.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.4),
          ),
        ]),
      );
}
