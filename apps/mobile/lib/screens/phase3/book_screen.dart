import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../../api/maps_service.dart';
import '../../api/models.dart';
import '../../api/phase3_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/place_search_sheet.dart';
import 'bookings_screen.dart';
import 'nearby_screen.dart';
import 'phase3_common.dart';

/// Book a Rakshak: pick the service, the time and the place, then send the request.
/// The server then finds a Rakshak and replies with a quote.
class BookScreen extends StatefulWidget {
  const BookScreen({super.key});

  @override
  State<BookScreen> createState() => _BookScreenState();
}

class _BookScreenState extends State<BookScreen> {
  late final AppState _state = AppScope.read(context);
  late Future<(List<ServiceType>, List<SavedPlace>)> _future = _load();

  ServiceType? _service;
  late DateTime _date = DateTime.now();
  TimeOfDay _start = TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours: 1)));
  int _hours = 2;
  SavedPlace? _saved;
  ({double lat, double lng})? _here;

  /// Any place found with "Search a place" (not saved, not where the phone is).
  PlaceResult? _searched;
  bool _locating = false;
  final _notes = TextEditingController();
  String? _error;

  // A repeated tap or a retry after a bad connection must never make two bookings.
  late final String _bookingId = _state.newId();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<(List<ServiceType>, List<SavedPlace>)> _load() async {
    final services = await _state.api.bookingServices();
    List<SavedPlace> places = const [];
    try {
      places = await _state.api.places();
    } catch (_) {}
    return (services, places);
  }

  void _reload() => setState(() => _future = _load());

  DateTime get _startAt => DateTime(_date.year, _date.month, _date.day, _start.hour, _start.minute);

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date.isBefore(now) ? now : _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 60)),
    );
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _start);
    if (t != null) setState(() => _start = t);
  }

  Future<void> _useHere() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return setState(() => _error = 'Location is turned off on this phone. Turn it on and try again.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return setState(() => _error = 'Location is not allowed. Allow it in Settings → App Permissions.');
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
      );
      if (mounted) {
        setState(() {
          _here = (lat: pos.latitude, lng: pos.longitude);
          _saved = null;
          _searched = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not get your location. Go near a window or outside and try again.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// "Search a place": any area, address or landmark, not only saved places.
  Future<void> _searchPlace() async {
    final p = await showPlaceSearch(context);
    if (p == null || !mounted) return;
    setState(() {
      _searched = p;
      _saved = null;
      _here = null;
      _error = null;
    });
  }

  Future<void> _send() async {
    final service = _service;
    if (service == null) return setState(() => _error = 'Choose a service.');
    if (_saved == null && _here == null && _searched == null) {
      return setState(() => _error = 'Choose where you need the Rakshak.');
    }
    final start = _startAt;
    if (!start.isAfter(DateTime.now())) return setState(() => _error = 'Choose a time in the future.');
    setState(() => _error = null);
    try {
      final b = await _state.api.createBooking(
        id: _bookingId,
        serviceType: service.id,
        windowStart: start,
        windowEnd: start.add(Duration(hours: _hours)),
        lat: _saved?.lat ?? _searched?.lat ?? _here!.lat,
        lng: _saved?.lng ?? _searched?.lng ?? _here!.lng,
        label: _saved != null
            ? (_saved!.address ?? _saved!.name)
            : _searched != null
                ? (_searched!.address.isEmpty ? _searched!.name : _searched!.address)
                : 'My current location',
        notes: _notes.text,
      );
      if (!mounted) return;
      showInfo(context, 'Booking request sent. We will send you a quote.');
      await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => BookingDetailScreen(booking: b)));
    } catch (e) {
      if (!mounted) return;
      if (phase3Unavailable(e)) {
        setState(() => _error = 'Booking is not available yet. We will let you know when it is.');
      } else {
        showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Book a Rakshak')),
        body: FutureBuilder<(List<ServiceType>, List<SavedPlace>)>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) {
              return phase3Unavailable(snap.error!) ? NotAvailableYet(onRetry: _reload) : LoadFailed(error: snap.error!, onRetry: _reload);
            }
            final (services, places) = snap.data!;
            if (services.isEmpty) return NotAvailableYet(onRetry: _reload);
            return _form(services, places);
          },
        ),
      );

  Widget _form(List<ServiceType> services, List<SavedPlace> places) {
    final end = _startAt.add(Duration(hours: _hours));
    return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 24), children: [
      const Text('Send a request first. You get a quote to accept before anything is confirmed.',
          style: TextStyle(fontSize: 17, color: AppColors.muted, height: 1.4)),
      const SizedBox(height: 18),
      const Text('Choose a service', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      const SizedBox(height: 10),
      MenuGroup(children: [
        for (final s in services)
          MenuRow(
            key: ValueKey('service-${s.id}'),
            icon: _serviceIcon(s.name),
            title: s.name,
            subtitle: s.description.isEmpty ? null : s.description,
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (_service?.id == s.id) const StatusPill('Selected', color: AppColors.green),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
            ]),
            onTap: () => setState(() => _service = s),
          ),
      ]),
      const SizedBox(height: 4),
      const FormLabel('Date'),
      Row(children: [
        Expanded(child: _pickBox(_dayText(_date), Icons.calendar_today_outlined, _pickDate)),
        const SizedBox(width: 12),
        Expanded(child: _pickBox(_start.format(context), Icons.schedule, _pickTime)),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final h in const [1, 2, 3, 4, 8]) PillChoice(label: '$h h', selected: h == _hours, onSelected: (_) => setState(() => _hours = h)),
      ]),
      const SizedBox(height: 6),
      Text('From ${windowText(_startAt, end)}', style: const TextStyle(color: AppColors.muted, fontSize: 14)),
      const FormLabel('Where'),
      Wrap(spacing: 8, runSpacing: 8, children: [
        PillChoice(
          label: _locating ? 'Finding you…' : 'My current location',
          icon: Icons.my_location,
          selected: _here != null && _saved == null && _searched == null,
          onSelected: (_) => _locating ? null : _useHere(),
        ),
        for (final p in places)
          PillChoice(
            label: p.name,
            icon: p.label == 'home' ? Icons.home_outlined : p.label == 'work' ? Icons.work_outline : Icons.place_outlined,
            selected: _saved?.id == p.id,
            onSelected: (_) => setState(() {
              _saved = p;
              _here = null;
              _searched = null;
            }),
          ),
        PillChoice(
          key: const Key('book-search-place'),
          label: _searched?.name ?? 'Search a place',
          icon: Icons.search,
          selected: _searched != null,
          onSelected: (_) => _searchPlace(),
        ),
      ]),
      if (_searched != null && _searched!.address.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text('Selected: ${_searched!.address}',
              key: const Key('book-place-selected'), style: const TextStyle(color: AppColors.green, fontWeight: FontWeight.w600)),
        ),
      if (places.isEmpty)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text('Tip: save Home and Work in Saved Places to pick them here, or search any place.', style: TextStyle(color: AppColors.muted, fontSize: 13.5)),
        ),
      const FormLabel('Notes (optional)'),
      TextField(
        controller: _notes,
        maxLength: 300,
        maxLines: 3,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: 'Anything the Rakshak should know'),
      ),
      if (_error != null) ...[
        const SizedBox(height: 8),
        NoticeBox(text: _error!, icon: Icons.error_outline, color: AppColors.redDark, background: AppColors.redSoft),
      ],
      const SizedBox(height: 14),
      OutlinedButton(
        key: const Key('see-nearby'),
        onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const NearbyScreen())),
        child: const Text('See Rakshaks near you'),
      ),
      const SizedBox(height: 12),
      BusyButton(label: 'Send request', onPressed: _send),
    ]);
  }

  Widget _pickBox(String text, IconData icon, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: InputDecorator(
          decoration: const InputDecoration(),
          child: Row(children: [
            Expanded(child: Text(text, style: const TextStyle(fontSize: 16))),
            Icon(icon, size: 18, color: AppColors.muted),
          ]),
        ),
      );

  IconData _serviceIcon(String name) {
    final n = name.toLowerCase();
    if (n.contains('guard')) return Icons.shield_outlined;
    if (n.contains('check') || n.contains('loved')) return Icons.favorite_border;
    if (n.contains('chhupa') || n.contains('discreet')) return Icons.visibility_outlined;
    return Icons.person_outline;
  }

  String _dayText(DateTime d) {
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day) return 'Today';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}';
  }
}
