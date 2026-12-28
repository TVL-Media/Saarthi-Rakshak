import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import 'guardian_requests.dart';

/// Trusted Guardians (design: "Trusted Guardian"). Setup step 1 of 2 and the Guardians tab.
class GuardiansScreen extends StatefulWidget {
  const GuardiansScreen({super.key, this.setupStep = false});
  final bool setupStep;

  @override
  State<GuardiansScreen> createState() => _GuardiansScreenState();
}

class _GuardiansScreenState extends State<GuardiansScreen> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      await AppScope.read(context).refreshGuardians();
    } catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _add() async {
    final added = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => const GuardianFormScreen()));
    if (added == true) {
      await _reload();
      if (mounted) showInfo(context, 'Invite sent by SMS.');
    }
  }

  Future<void> _edit(Guardian g) async {
    final changed = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => GuardianFormScreen(existing: g)));
    if (changed == true) await _reload();
  }

  Future<void> _testSos() async {
    final state = AppScope.read(context);
    if (!await confirm(
      context,
      'Send a test SOS?',
      'Your guardians get an SMS marked TEST. They do not need to do anything. You can send 5 a day.',
      yes: 'Send test',
      no: 'Not now',
    )) {
      return;
    }
    try {
      await state.api.testSos(state.newId());
      if (mounted) showInfo(context, 'Test sent. Ask a guardian if they got it.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final list = state.guardians;
    final max = state.me?.rule('guardian.max_count', 5) ?? 5;
    final active = list.where((g) => g.status != 'declined').length;
    final accepted = list.where((g) => g.status == 'accepted').length;

    // In the bottom-bar tab there is nothing to put in a top bar (no back, no step), so the page
    // starts with its title like the other tabs.
    final showBar = widget.setupStep || Navigator.canPop(context);
    return Scaffold(
      appBar: showBar
          ? AppBar(
              title: widget.setupStep ? const Text('Step 1 of 2', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppColors.muted)) : null,
              titleSpacing: widget.setupStep ? 20 : null,
              centerTitle: false,
              automaticallyImplyLeading: !widget.setupStep,
            )
          : null,
      body: SafeArea(
        top: !showBar,
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, showBar ? 4 : 12, 20, 24),
            children: [
              TabHeader(
                'Safety Circle',
                subtitle: accepted == 0
                    ? 'Nobody gets your SOS yet'
                    : accepted == 1
                        ? 'One person gets your SOS'
                        : '$accepted people get your SOS',
                trailing: FilledButton.icon(
                  key: const Key('add-guardian'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 46), padding: const EdgeInsets.symmetric(horizontal: 18), shape: const StadiumBorder()),
                  onPressed: active >= max ? null : _add,
                  icon: const Icon(Icons.person_add_alt, size: 20),
                  label: const Text('Add'),
                ),
              ),
              const GuardianRequests(),
              if (_loading && list.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (list.isEmpty)
                const AppCard(
                  child: EmptyState(
                    icon: Icons.group_add_outlined,
                    text: 'Add someone you trust. They get an SMS invite and need no app.',
                  ),
                )
              else
                for (final g in list)
                  Padding(padding: const EdgeInsets.only(bottom: 12), child: _GuardianTile(guardian: g, onTap: () => _edit(g))),
              if (active >= max) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('You have $max guardians', style: const TextStyle(color: AppColors.muted))),
              const SizedBox(height: 12),
              AppCard(
                onTap: accepted == 0 ? null : _testSos,
                padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                child: Row(children: [
                  const IconTile(Icons.notifications_none, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Send a test SOS', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
                      Text(accepted == 0 ? 'Needs a guardian who accepted' : 'Check that alerts reach them',
                          style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
                    ]),
                  ),
                  const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 22),
                ]),
              ),
              const SizedBox(height: 12),
              const NoticeBox(
                icon: Icons.check,
                color: AppColors.ink,
                background: AppColors.greenSoft,
                text: 'Guardians do not need the app. They accept by SMS.',
              ),
              if (widget.setupStep) ...[
                const SizedBox(height: 20),
                if (accepted == 0 && list.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: Text(
                      'SOS alerts already reach guardians who have not answered yet. Journeys need at least one who accepted.',
                      style: TextStyle(color: AppColors.muted),
                    ),
                  ),
                FilledButton(
                  onPressed: list.isEmpty ? null : () => state.guardiansStepDone(),
                  child: const Text('Continue'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _GuardianTile extends StatelessWidget {
  const _GuardianTile({required this.guardian, required this.onTap});
  final Guardian guardian;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = guardian;
    final accepted = g.status == 'accepted';
    final (line, color) = switch (g.status) {
      'accepted' => ('Accepted · gets your SOS', AppColors.green),
      'declined' => ('Declined the invite', AppColors.muted),
      _ => ('Invited, not accepted yet', AppColors.amber),
    };
    final phone = g.phone;
    final hasButtons = accepted && phone != null && phone.isNotEmpty;
    return AppCard(
      key: Key('guardian-${g.id}'),
      color: accepted ? null : AppColors.cream,
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Initials(g.name, size: 46),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600)),
              Text(
                (g.relation ?? '').isNotEmpty ? g.relation! : (phone != null ? prettyPhone(phone) : (g.phoneMasked ?? '')),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(line, style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w500)),
            ]),
          ),
          if (!hasButtons)
            IconButton.filledTonal(
              style: IconButton.styleFrom(backgroundColor: AppColors.cream, minimumSize: const Size(36, 36), padding: EdgeInsets.zero),
              tooltip: 'Edit',
              onPressed: onTap,
              icon: const Icon(Icons.tune, size: 18, color: AppColors.ink),
            ),
        ]),
        if (hasButtons) const SizedBox(height: 10),
        if (hasButtons) Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.green, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 16), textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFamily: AppColors.appFont), shape: const StadiumBorder()),
              onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone)),
              icon: const Icon(Icons.phone_outlined, size: 18),
              label: const Text('Call'),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                  backgroundColor: AppColors.cream, side: BorderSide.none, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 16), textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFamily: AppColors.appFont), shape: const StadiumBorder()),
              onPressed: () => launchUrl(Uri(scheme: 'sms', path: phone)),
              icon: const Icon(Icons.chat_bubble_outline, size: 17),
              label: const Text('Message'),
            ),
          ],
          IconButton.filledTonal(
            style: IconButton.styleFrom(backgroundColor: AppColors.cream, minimumSize: const Size(36, 36), padding: EdgeInsets.zero),
            tooltip: 'Edit',
            onPressed: onTap,
            icon: const Icon(Icons.tune, size: 18, color: AppColors.ink),
          ),
        ]),
      ]),
    );
  }
}

/// Add guardian (design 37) and Edit guardian (design 38).
class GuardianFormScreen extends StatefulWidget {
  const GuardianFormScreen({super.key, this.existing});
  final Guardian? existing;

  @override
  State<GuardianFormScreen> createState() => _GuardianFormScreenState();
}

class _GuardianFormScreenState extends State<GuardianFormScreen> {
  static const _relations = ['Parent', 'Brother', 'Sister', 'Partner', 'Friend', 'Other'];
  late final _name = TextEditingController(text: widget.existing?.name);
  final _phone = TextEditingController();
  late final _relation = TextEditingController(text: widget.existing?.relation);
  late String _chip = _relations.contains(widget.existing?.relation) ? widget.existing!.relation! : ((widget.existing?.relation ?? '').isEmpty ? '' : 'Other');
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _relation.dispose();
    super.dispose();
  }

  /// Fills name and number from the phone's contact picker.
  Future<void> _pickContact() async {
    try {
      final c = await AppScope.read(context).engine.pickContact();
      if (c == null || !mounted) return;
      final phone = normaliseIndianMobile(c.phone);
      setState(() {
        if (c.name.trim().isNotEmpty && _name.text.trim().isEmpty) _name.text = c.name.trim();
        _phone.text = phone == null ? c.phone : phone.substring(3); // the +91 is shown in front
        _error = phone == null ? 'This contact has no Indian mobile number.' : null;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open your contacts.');
    }
  }

  Future<void> _save() async {
    final api = AppScope.read(context).api;
    final name = _name.text.trim();
    if (name.isEmpty || name.length > 60) return setState(() => _error = 'Enter a name (up to 60 characters).');
    final editing = widget.existing != null;
    final relation = editing ? _relation.text.trim() : (_chip == 'Other' ? _relation.text.trim() : _chip);
    if (relation.length > 40) return setState(() => _error = 'Relation can be at most 40 characters.');
    try {
      if (!editing) {
        final phone = normaliseIndianMobile(_phone.text);
        if (phone == null) return setState(() => _error = 'Enter a 10-digit Indian mobile number.');
        if (phone == AppScope.read(context).me?.phone) return setState(() => _error = 'You can’t add your own number.');
        await api.addGuardian(name, phone, relation);
      } else {
        await api.updateGuardian(widget.existing!.id, name: name, relation: relation);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _remove() async {
    final g = widget.existing!;
    final first = g.name.split(' ').first;
    if (!await confirm(context, 'Remove $first?', 'They will not get your SOS alerts or see your journeys.',
        yes: 'Remove guardian', no: 'Keep guardian', danger: true)) {
      return;
    }
    try {
      await AppScope.read(context).api.removeGuardian(g.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _resend() async {
    try {
      await AppScope.read(context).api.resendInvite(widget.existing!.id);
      if (mounted) showInfo(context, 'Invite sent again.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _share() async {
    try {
      final text = await AppScope.read(context).api.inviteLinkText(widget.existing!.id);
      await SharePlus.instance.share(ShareParams(text: text, subject: 'Sarthi Rakshak guardian invite'));
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text(t, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
      );

  Widget _whiteButton(IconData icon, String text, VoidCallback onTap, {Key? key}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: key,
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: SizedBox(
              height: 50,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 20),
                const SizedBox(width: 8),
                Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600))),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final g = widget.existing;
    final editing = g != null;
    final first = (g?.name ?? '').split(' ').first;
    final (statusLabel, statusColor) = switch (g?.status) {
      'accepted' => ('Accepted', AppColors.green),
      'declined' => ('Declined', AppColors.muted),
      _ => ('Invited', AppColors.amber),
    };
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit guardian' : 'Add guardian')),
      body: Column(children: [
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
            children: [
              if (editing) ...[
                AppCard(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Row(children: [
                    Initials(g.name, size: 46),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(g.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                        Text(g.phone != null ? prettyPhone(g.phone!) : (g.phoneMasked ?? ''),
                            style: const TextStyle(fontSize: 13.5, color: AppColors.muted)),
                      ]),
                    ),
                    StatusPill(statusLabel, color: statusColor),
                  ]),
                ),
                const SizedBox(height: 16),
                _label('Name'),
                TextField(controller: _name, textCapitalization: TextCapitalization.words),
                const SizedBox(height: 14),
                _label('Relation'),
                TextField(controller: _relation, textCapitalization: TextCapitalization.sentences),
                const SizedBox(height: 16),
                if (g.phone != null) _whiteButton(Icons.phone_outlined, 'Call $first', () => launchUrl(Uri.parse('tel:${g.phone}'))),
                if (g.status == 'pending') _whiteButton(Icons.send_outlined, 'Send invite again', _resend, key: const Key('resend-invite')),
                if (g.status == 'pending') _whiteButton(Icons.share_outlined, 'Share invite link', _share, key: const Key('share-invite-link')),
              ] else ...[
                const Text('Add someone you trust. They get an SMS invite and do not need the app.',
                    style: TextStyle(fontSize: 14.5, color: AppColors.muted, height: 1.4)),
                const SizedBox(height: 16),
                _whiteButton(Icons.group_outlined, 'Choose from contacts', _pickContact, key: const Key('pick-contact')),
                _label('Full name'),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Enter their name'),
                ),
                const SizedBox(height: 14),
                _label('Mobile number'),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 54,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: const Text('+91', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('guardian-phone'),
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      inputFormatters: [IndianMobileFormatter()],
                      decoration: const InputDecoration(hintText: '98765 43210'),
                    ),
                  ),
                ]),
                const SizedBox(height: 18),
                _label('Relation'),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final r in _relations)
                    ChoiceChip(
                      label: Text(r),
                      selected: _chip == r,
                      selectedColor: AppColors.navy,
                      backgroundColor: Colors.white,
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      labelStyle: TextStyle(color: _chip == r ? Colors.white : AppColors.ink, fontWeight: FontWeight.w600, fontSize: 14.5),
                      showCheckmark: false,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() => _chip = _chip == r ? '' : r),
                    ),
                ]),
                if (_chip == 'Other') ...[
                  const SizedBox(height: 12),
                  TextField(controller: _relation, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(hintText: 'Relation')),
                ],
                const SizedBox(height: 20),
                _label('They can'),
                const MenuGroup(children: [
                  MenuRow(icon: Icons.notifications_none, title: 'Get your SOS alerts', trailing: const Icon(Icons.check_circle, color: AppColors.green, size: 20)),
                  MenuRow(icon: Icons.location_on_outlined, title: 'See your live location', subtitle: 'Only during an SOS or journey', trailing: const Icon(Icons.check_circle, color: AppColors.green, size: 20)),
                  MenuRow(icon: Icons.schedule, title: 'Know if you miss a check-in', trailing: const Icon(Icons.check_circle, color: AppColors.green, size: 20)),
                ]),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(_error!, style: const TextStyle(color: AppColors.red, fontSize: 14, fontWeight: FontWeight.w600)),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: BusyButton(label: editing ? 'Save changes' : 'Send invite', onPressed: _save),
        ),
        if (editing)
          SizedBox(
            height: 52,
            child: Center(
              child: TextButton(
                key: const Key('remove-guardian'),
                onPressed: _remove,
                child: const Text('Remove guardian', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.redDark)),
              ),
            ),
          )
        else
          const SizedBox(height: 20),
      ]),
    );
  }
}
