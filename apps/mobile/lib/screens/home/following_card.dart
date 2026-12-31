import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../state/app_state.dart';
import '../../state/follow_links.dart';
import '../../theme.dart';
import '../../widgets/common.dart';

/// Home, for a guardian: the live maps of people they are following now (a journey or an SOS).
/// The map opens in the browser; this is the way back after the browser or the app was closed.
/// Nothing shows when no one is sharing.
class FollowingCard extends StatelessWidget {
  const FollowingCard({super.key});

  @override
  Widget build(BuildContext context) {
    final follows = liveFollows(AppScope.of(context).notices, DateTime.now());
    if (follows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Following now', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.3, height: 1.2)),
        const Padding(
          padding: EdgeInsets.only(top: 2, bottom: 12),
          child: Text('People who shared their live location with you', style: TextStyle(fontSize: 13.5, color: AppColors.muted)),
        ),
        for (final f in follows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              key: Key('follow-${f.who}'),
              padding: const EdgeInsets.all(16),
              onTap: () => launchUrl(Uri.parse(f.url), mode: LaunchMode.externalApplication),
              child: Row(children: [
                IconTile(f.sos ? Icons.sos : Icons.route_outlined, size: 44, color: f.sos ? AppColors.red : AppColors.navy),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(f.who, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(f.sos ? 'SOS: live location' : 'On a journey',
                        style: TextStyle(fontSize: 13.5, color: f.sos ? AppColors.red : AppColors.muted, fontWeight: f.sos ? FontWeight.w600 : FontWeight.w400)),
                  ]),
                ),
                const Text('Open live map', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600, fontSize: 14)),
                const Icon(Icons.chevron_right, color: AppColors.red, size: 22),
              ]),
            ),
          ),
      ]),
    );
  }
}
