import 'package:flutter/material.dart';

import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';

/// "Priya asked you to be their guardian": one card per request, shown until it is answered
/// (nothing when none wait). On Home, Guardians and Notifications.
class GuardianRequests extends StatelessWidget {
  const GuardianRequests({super.key});

  @override
  Widget build(BuildContext context) {
    final requests = AppScope.of(context).guardianRequests;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in requests)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _RequestCard(r, key: ValueKey('guardian-request-${r.id}')),
          ),
      ],
    );
  }
}

class _RequestCard extends StatefulWidget {
  const _RequestCard(this.request, {super.key});
  final GuardianRequest request;

  @override
  State<_RequestCard> createState() => _RequestCardState();
}

class _RequestCardState extends State<_RequestCard> {
  bool _busy = false;

  String get _who => widget.request.fromName ?? 'Someone you know';

  Future<void> _answer(bool accept) async {
    if (!accept &&
        !await confirm(context, 'Decline this request?', '$_who will not be able to ask you again.',
            yes: 'Decline', danger: true)) {
      return;
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await AppScope.read(context).answerGuardianRequest(widget.request, accept: accept);
      messenger.showSnackBar(
          SnackBar(content: Text(accept ? 'You are now a guardian of $_who.' : 'Request declined.')));
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const IconTile(Icons.group_add_outlined, color: AppColors.red),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('$_who asked you to be their guardian',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, height: 1.3)),
                const SizedBox(height: 3),
                const Text('If they press SOS, you will be alerted with their live location.',
                    style: TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35)),
                const SizedBox(height: 3),
                Text(ago(widget.request.invitedAt), style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _answer(false), child: const Text('Decline'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: _busy ? null : () => _answer(true), child: const Text('Accept'))),
          ]),
        ]),
      );
}
