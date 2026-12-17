import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../api/phase3_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import 'book_screen.dart';
import 'phase3_common.dart';

/// My bookings, newest first, and the button to book a Rakshak.
class BookingsScreen extends StatefulWidget {
  const BookingsScreen({super.key});

  @override
  State<BookingsScreen> createState() => _BookingsScreenState();
}

class _BookingsScreenState extends State<BookingsScreen> {
  late final AppState _state = AppScope.read(context);
  late Future<List<Booking>> _future = _state.api.bookings();
  bool _active = true;

  Future<void> _reload() async {
    final f = _state.api.bookings();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {}
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('My bookings')),
        body: FutureBuilder<List<Booking>>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) {
              return phase3Unavailable(snap.error!) ? NotAvailableYet(onRetry: _reload) : LoadFailed(error: snap.error!, onRetry: _reload);
            }
            final all = snap.data!;
            final list = all.where((b) => b.finished == !_active).toList();
            return Column(children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), physics: const AlwaysScrollableScrollPhysics(), children: [
                    Row(children: [
                      PillChoice(key: const Key('bookings-active'), label: 'Active', selected: _active, onSelected: (_) => setState(() => _active = true)),
                      const SizedBox(width: 8),
                      PillChoice(key: const Key('bookings-past'), label: 'Past', selected: !_active, onSelected: (_) => setState(() => _active = false)),
                    ]),
                    const SizedBox(height: 14),
                    if (list.isEmpty)
                      EmptyState(
                        icon: Icons.event_available_outlined,
                        text: _active
                            ? 'No bookings yet. Book a Rakshak for a visit, a guard or a check on a loved one.'
                            : 'No past bookings.',
                      )
                    else
                      MenuGroup(children: [
                        for (final b in list)
                          MenuRow(
                            icon: _serviceIcon(b.serviceName),
                            title: b.serviceName,
                            subtitle: windowText(b.windowStart, b.windowEnd),
                            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                              StatusPill(statusLabel(b.status), color: statusColor(b.status)),
                              const SizedBox(width: 6),
                              const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                            ]),
                            onTap: () => _open(BookingDetailScreen(booking: b)),
                          ),
                      ]),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: FilledButton(onPressed: () => _open(const BookScreen()), child: const Text('Book a Rakshak')),
              ),
            ]);
          },
        ),
      );
}

IconData _serviceIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('guard')) return Icons.shield_outlined;
  if (n.contains('check') || n.contains('loved')) return Icons.favorite_border;
  if (n.contains('chhupa') || n.contains('discreet')) return Icons.visibility_outlined;
  return Icons.shield_outlined;
}

/// One booking: where it stands, the quote to accept, the Rakshak, and the history.
/// Refreshes by itself while open (push messages also tell you when something changes).
class BookingDetailScreen extends StatefulWidget {
  const BookingDetailScreen({super.key, required this.booking});
  final Booking booking;

  @override
  State<BookingDetailScreen> createState() => _BookingDetailScreenState();
}

class _BookingDetailScreenState extends State<BookingDetailScreen> with WidgetsBindingObserver {
  late final AppState _state = AppScope.read(context);
  late Booking _b = widget.booking;
  Timer? _timer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _refresh();
    } else {
      _timer?.cancel();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_b.finished) return;
    _timer = Timer(const Duration(seconds: 15), _refresh);
  }

  Future<void> _refresh() async {
    if (_refreshing || !mounted) return;
    _refreshing = true;
    try {
      final b = await _state.api.booking(_b.id);
      if (mounted) setState(() => _b = b);
    } catch (_) {
      // Keep what is on screen; try again at the next tick.
    } finally {
      _refreshing = false;
      if (mounted) _schedule();
    }
  }

  Future<void> _act(Future<Booking> Function() call) async {
    try {
      final b = await call();
      if (!mounted) return;
      setState(() => _b = b);
      _schedule();
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _cancel() async {
    final extra = _b.cancelMessage;
    final ok = await confirm(
      context,
      'Cancel this booking?',
      extra == null || extra.isEmpty ? 'The Rakshak will be told.' : extra,
      yes: 'Cancel booking',
      danger: true,
    );
    if (ok) await _act(() => _state.api.cancelBooking(_b.id));
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    final matching = b.matching;
    final searching = !b.finished && b.rakshak == null && matching != null && matching.state != 'no_match' && (b.status == 'requested' || b.status == 'confirmed');
    final quoted = b.status == 'quoted' && b.quote != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Booking details')),
      body: Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), physics: const AlwaysScrollableScrollPhysics(), children: [
              if (quoted)
                const NoticeBox(
                  text: 'Your quote is ready. Please check it before you accept.',
                  icon: Icons.description_outlined,
                  color: AppColors.ink,
                  background: AppColors.redSoft,
                )
              else
                Row(children: [
                  StatusPill(statusLabel(b.status), color: statusColor(b.status)),
                ]),
              const SizedBox(height: 14),
              MenuGroup(children: [
                MenuRow(icon: _serviceIcon(b.serviceName), title: b.serviceName, subtitle: b.placeLabel.isEmpty ? null : b.placeLabel, trailing: const SizedBox.shrink()),
                MenuRow(
                  icon: Icons.calendar_today_outlined,
                  title: DateFormat('EEEE, d MMMM').format(b.windowStart.toLocal()),
                  subtitle: windowText(b.windowStart, b.windowEnd),
                  trailing: const SizedBox.shrink(),
                ),
                if (b.rakshak != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                    child: Row(children: [
                      Initials(b.rakshak!.firstName, size: 46),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(b.rakshak!.firstName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                          const Text('Your verified Rakshak', style: TextStyle(color: AppColors.muted, fontSize: 14.5)),
                        ]),
                      ),
                      if (b.rakshak!.etaMinutes != null && !b.finished)
                        StatusPill('~${b.rakshak!.etaMinutes} min', color: AppColors.green)
                      else
                        const StatusPill('Verified', color: AppColors.green),
                    ]),
                  ),
                if (quoted || b.quote != null)
                  MenuRow(
                    icon: Icons.description_outlined,
                    title: 'Quote amount',
                    subtitle: b.quote?.note != null && b.quote!.note!.isNotEmpty ? b.quote!.note! : 'Set by the team for this request',
                    trailing: Text(b.quote == null ? 'Shown here' : money(b.quote!.amountPaise),
                        style: TextStyle(fontSize: b.quote == null ? 15 : 19, fontWeight: b.quote == null ? FontWeight.w400 : FontWeight.w800, color: b.quote == null ? AppColors.muted : AppColors.ink)),
                  ),
                if (b.notes != null && b.notes!.isNotEmpty)
                  MenuRow(icon: Icons.notes, title: 'Notes', subtitle: b.notes!, trailing: const SizedBox.shrink()),
              ]),
              if (quoted && b.quote!.expiresAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8, left: 4),
                  child: Text('Valid until ${dateTime(b.quote!.expiresAt!)}', style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                ),
              // The request is sent; a Rakshak is found and a quote sent by our team (no Rakshak app yet),
              // which can take a while. A clear "sent" message, not a spinner that never stops.
              if (searching) ...[
                const SizedBox(height: 14),
                const NoticeBox(
                  key: Key('booking-sent'),
                  text: 'Request sent. We are finding a Rakshak for this time and will send you a quote to accept. '
                      'You will get a notification, so you can close this screen. Pull down to check for updates.',
                  icon: Icons.check_circle_outline,
                  color: AppColors.green,
                  background: AppColors.greenSoft,
                ),
              ],
              if (!b.finished && matching?.state == 'no_match') ...[
                const SizedBox(height: 14),
                NoticeBox(text: matching?.message ?? 'No Rakshak is free for this time yet. We will keep trying and tell you.'),
              ],
              if (b.history.isNotEmpty) ...[
                const SizedBox(height: 14),
                AppCard(
                  child: Column(children: [
                    for (var i = 0; i < b.history.length; i++)
                      Padding(
                        padding: EdgeInsets.only(bottom: i == b.history.length - 1 ? 0 : 14),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          const Padding(padding: EdgeInsets.only(top: 5), child: Icon(Icons.circle, size: 11, color: AppColors.red)),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(statusLabel(b.history[i].status), style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700)),
                              Text(dateTime(b.history[i].at), style: const TextStyle(color: AppColors.muted, fontSize: 14.5)),
                            ]),
                          ),
                        ]),
                      ),
                  ]),
                ),
              ],
            ]),
          ),
        ),
        if (quoted || (!b.finished && b.canCancel))
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (quoted) ...[
                BusyButton(label: 'Accept quote', onPressed: () => _act(() => _state.api.acceptQuote(b.id))),
                const SizedBox(height: 8),
                OutlinedButton(onPressed: () => _act(() => _state.api.declineQuote(b.id)), child: const Text('Decline')),
              ],
              if (!b.finished && b.canCancel)
                TextButton(
                  onPressed: _cancel,
                  child: const Text('Cancel booking', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w700, fontSize: 17)),
                ),
            ]),
          ),
      ]),
    );
  }
}
