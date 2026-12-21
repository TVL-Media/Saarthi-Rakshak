import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';

import '../../api/api_client.dart';
import '../../api/phase2_api.dart';
import '../../state/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/format.dart';
import '../phase3/nearby_screen.dart';
import '../settings/settings_screen.dart' show ReportProblemScreen;
import 'rakshak_screen.dart';

const postCategories = {
  'lighting': ('Poor lighting', Icons.lightbulb_outline),
  'unsafe_spot': ('Unsafe spot', Icons.warning_amber_outlined),
  'harassment_area': ('Harassment', Icons.report_outlined),
  'road': ('Road problem', Icons.add_road),
  'other': ('Other', Icons.info_outline),
};

/// Community safety (feature 22): reports from people in Noida, shown after an admin checks them.
class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key});

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  late final AppState _state = AppScope.read(context);
  String? _area;
  String? _cat;
  List<String> _areas = const [];
  List<CommunityPost>? _posts;
  String? _error;

  /// Reports this user sent (newest first), shown under the report button with their status.
  List<CommunityPost> _mine = const [];

  @override
  void initState() {
    super.initState();
    _state.api.communityAreas().then((a) {
      if (mounted) setState(() => _areas = a);
    }).catchError((_) {});
    _load();
  }

  Future<void> _loadMine() async {
    try {
      final m = await _state.api.myCommunityReports();
      m.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (mounted) setState(() => _mine = m);
    } catch (_) {
      // The posts list shows the connection problem; this list just stays as it was.
    }
  }

  Future<void> _load() async {
    unawaited(_loadMine());
    try {
      final p = await _state.api.communityPosts(_area);
      if (mounted) {
        setState(() {
          _posts = p;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not load reports. Pull down to try again.');
    }
  }

  Future<void> _pickArea() async {
    final a = await pickArea(context, _areas, allowAll: true);
    if (a == null) return;
    setState(() {
      _area = a.isEmpty ? null : a;
      _posts = null;
    });
    await _load();
  }

  Future<void> _flag(CommunityPost p) async {
    final c = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Report this post'),
        content: TextField(controller: c, maxLength: 300, maxLines: 3, decoration: const InputDecoration(hintText: 'What is wrong with it?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(ctx, c.text.trim()),
            child: const Text('Report'),
          ),
        ],
      ),
    );
    if (reason == null || reason.length < 3) return;
    try {
      await _state.api.flagPost(p.id, reason);
      if (mounted) showInfo(context, 'Thanks. Our team will check this post.');
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _go(Widget w) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => w));
    await _load();
  }

  void _openPost(CommunityPost p) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppColors.cream,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
            child: PostCard(post: p, onFlag: () {
              Navigator.pop(ctx);
              _flag(p);
            }),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final all = _posts;
    final posts = all?.where((p) => _cat == null || p.category == _cat).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Community'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 20),
            child: RoundIconButton(
              key: const Key('community-add'),
              icon: Icons.add,
              tooltip: 'Report a safety issue',
              onPressed: () => _go(CommunityReportScreen(areas: _areas)),
            ),
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              SizedBox(
                height: 48,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: PillChoice(label: 'All', selected: _cat == null, onSelected: (_) => setState(() => _cat = null)),
                  ),
                  for (final e in postCategories.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: PillChoice(label: e.value.$1, selected: _cat == e.key, onSelected: (_) => setState(() => _cat = e.key)),
                    ),
                ]),
              ),
              const SizedBox(height: 10),
              AppCard(
                onTap: _pickArea,
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
                child: Row(children: [
                  const Icon(Icons.place_outlined, color: AppColors.red),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_area ?? 'All of Noida', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
                  const Icon(Icons.expand_more, color: AppColors.muted),
                ]),
              ),
              const SizedBox(height: 14),
              if (_error != null) NoticeBox(text: _error!, icon: Icons.error_outline, color: AppColors.red, background: AppColors.redSoft),
              if (posts == null && _error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
              if (posts != null && posts.isEmpty)
                const AppCard(child: EmptyState(icon: Icons.groups_outlined, text: 'No reports for this area yet.')),
              if (posts != null && posts.isNotEmpty)
                MenuGroup(children: [
                  for (final p in posts)
                    MenuRow(
                      icon: Icons.warning_amber_rounded,
                      title: (postCategories[p.category] ?? postCategories['other']!).$1,
                      subtitle: '${p.area}. ${ago(p.createdAt)}',
                      onTap: () => _openPost(p),
                    ),
                ]),
              const SizedBox(height: 14),
              const NoticeBox(
                text: 'Our team checks every report before it appears.',
                icon: Icons.check,
                color: AppColors.green,
                background: AppColors.greenSoft,
              ),
              const SizedBox(height: 14),
              MenuGroup(children: [
                if (_state.feature3('nearby'))
                  MenuRow(icon: Icons.shield_outlined, title: 'Rakshaks near you', subtitle: 'See who is online', onTap: () => _go(const NearbyScreen())),
                if (_state.feature('rakshak'))
                  MenuRow(icon: Icons.star_outline, title: 'Become a Rakshak', subtitle: 'Help people in your area', onTap: () => _go(const RakshakScreen())),
                MenuRow(
                  icon: Icons.assignment_outlined,
                  title: 'My reports',
                  subtitle: _mine.isEmpty ? 'Reports you sent' : '${_mine.length} sent',
                  onTap: () => _go(const MyReportsScreen()),
                ),
              ]),
              const SizedBox(height: 14),
              Text.rich(
                TextSpan(children: [
                  const TextSpan(text: 'To complain about a post, report it or contact our grievance officer through '),
                  WidgetSpan(
                    alignment: PlaceholderAlignment.baseline,
                    baseline: TextBaseline.alphabetic,
                    child: GestureDetector(
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReportProblemScreen())),
                      child: const Text('Help & Support', style: TextStyle(color: AppColors.red, fontWeight: FontWeight.w600, fontSize: 13)),
                    ),
                  ),
                  const TextSpan(text: '.'),
                ]),
                style: const TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4),
              ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: FilledButton(
            key: const Key('community-report'),
            onPressed: () => _go(CommunityReportScreen(areas: _areas)),
            child: const Text('Report a safety issue'),
          ),
        ),
      ]),
    );
  }
}

class PostCard extends StatelessWidget {
  const PostCard({super.key, required this.post, this.onFlag});
  final CommunityPost post;
  final VoidCallback? onFlag;

  @override
  Widget build(BuildContext context) {
    final cat = postCategories[post.category] ?? postCategories['other']!;
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconTile(cat.$2, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(cat.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${post.area} · ${ago(post.createdAt)}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ]),
          ),
          if (post.official) const StatusPill('Official', color: AppColors.green),
          if (post.status != null) statusPill(post.status!),
          if (onFlag != null && !post.official)
            IconButton(tooltip: 'Report this post', icon: const Icon(Icons.flag_outlined, color: AppColors.muted, size: 20), onPressed: onFlag),
        ]),
        const SizedBox(height: 10),
        Text(post.body, style: const TextStyle(fontSize: 15, height: 1.45)),
        if (post.photoUrl != null) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(post.photoUrl!, height: 180, width: double.infinity, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
        ],
        if (post.reason != null && post.status != 'published') ...[
          const SizedBox(height: 8),
          Text('Reason: ${post.reason}', style: const TextStyle(color: AppColors.red, fontSize: 13.5)),
        ],
      ]),
    );
  }

  static Widget statusPill(String s) => switch (s) {
        'published' => const StatusPill('Published', color: AppColors.green),
        'pending' => const StatusPill('In review', color: AppColors.amber),
        'rejected' => const StatusPill('Not published', color: AppColors.red),
        _ => const StatusPill('Removed', color: AppColors.muted),
      };
}

/// Area picker (Noida sectors). Returns '' for "All of Noida" when [allowAll].
Future<String?> pickArea(BuildContext context, List<String> areas, {bool allowAll = false}) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cream,
      builder: (ctx) => _AreaSheet(areas: areas, allowAll: allowAll),
    );

class _AreaSheet extends StatefulWidget {
  const _AreaSheet({required this.areas, required this.allowAll});
  final List<String> areas;
  final bool allowAll;

  @override
  State<_AreaSheet> createState() => _AreaSheetState();
}

class _AreaSheetState extends State<_AreaSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final list = widget.areas.where((a) => a.toLowerCase().contains(_q.toLowerCase())).toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom),
          child: Column(children: [
            TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search sector or area'),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(children: [
                if (widget.allowAll && _q.isEmpty) ListTile(title: const Text('All of Noida'), onTap: () => Navigator.pop(context, '')),
                for (final a in list) ListTile(title: Text(a), onTap: () => Navigator.pop(context, a)),
                if (list.isEmpty && _q.trim().length >= 2)
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: Text('Use "${_q.trim()}"'),
                    onTap: () => Navigator.pop(context, _q.trim()),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class CommunityReportScreen extends StatefulWidget {
  const CommunityReportScreen({super.key, required this.areas});
  final List<String> areas;

  @override
  State<CommunityReportScreen> createState() => _CommunityReportScreenState();
}

class _CommunityReportScreenState extends State<CommunityReportScreen> {
  String _category = 'unsafe_spot';
  String? _area;
  final _body = TextEditingController();
  XFile? _photo;
  String? _error;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final f = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1280, maxHeight: 1280, imageQuality: 75);
    if (f != null) setState(() => _photo = f);
  }

  Future<void> _send() async {
    if (_area == null) {
      setState(() => _error = 'Choose the area.');
      return;
    }
    final state = AppScope.read(context);
    setState(() => _error = null);
    try {
      String? photoKey;
      if (_photo != null) {
        final size = await File(_photo!.path).length();
        if (size > 1024 * 1024) {
          setState(() => _error = 'The photo is too large. Take it again.');
          return;
        }
        if (mounted) setState(() => _progress = 'Uploading the photo…');
        final link = await state.api.communityPhotoLink(size);
        try {
          await state.api.uploadFile(link, _photo!.path);
        } on ApiException {
          // The photo is optional: a file storage problem must not stop the report itself.
          if (mounted) {
            setState(() => _error = 'The photo could not be uploaded, so your report was not sent. '
                'Try again, or remove the photo (✕) and send the report without it.');
          }
          return;
        }
        photoKey = link.key;
      }
      if (mounted) setState(() => _progress = 'Sending your report…');
      await state.api.communityReport({
        'id': _id,
        'category': _category,
        'area': _area,
        'body': _body.text.trim(),
        'photoKey': ?photoKey,
      });
      if (mounted) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const _ReportSent()));
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = 'Your report was not sent. ${e.message}');
    } catch (_) {
      // Never fail silently (a photo upload problem used to leave the button spinning).
      if (mounted) setState(() => _error = 'Your report was not sent. Please try again.');
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  /// The same id on every try, so trying again never sends the report twice.
  final _id = const Uuid().v4();

  /// What is happening while sending (the photo first, then the report).
  String? _progress;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Report an issue')),
        body: Column(children: [
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 16), children: [
              const Text('What is the problem?', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in postCategories.entries)
                  PillChoice(label: e.value.$1, selected: _category == e.key, onSelected: (_) => setState(() => _category = e.key)),
              ]),
              const FormLabel('Where'),
              InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () async {
                  final a = await pickArea(context, widget.areas);
                  if (a != null && a.isNotEmpty) setState(() => _area = a);
                },
                child: InputDecorator(
                  decoration: const InputDecoration(),
                  child: Text(_area ?? 'Search area or use my location',
                      style: TextStyle(fontSize: 16, color: _area == null ? AppColors.muted : AppColors.ink)),
                ),
              ),
              const FormLabel('What happened?'),
              TextField(
                key: const Key('report-body'),
                controller: _body,
                minLines: 4,
                maxLines: 8,
                maxLength: 500,
                decoration: const InputDecoration(hintText: 'Add a short description', counterText: ''),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Do not write names, phone numbers or emails.', style: TextStyle(color: AppColors.muted, fontSize: 14)),
              ),
              const SizedBox(height: 14),
              if (_photo == null)
                MenuGroup(children: [
                  MenuRow(
                    key: const Key('add-photo'),
                    icon: Icons.photo_camera_outlined,
                    title: 'Add a photo',
                    subtitle: 'Optional. No faces or number plates',
                    onTap: _pickPhoto,
                  ),
                ])
              else
                Stack(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(20), child: Image.file(File(_photo!.path), height: 180, width: double.infinity, fit: BoxFit.cover)),
                  Positioned(
                    right: 8,
                    top: 8,
                    child: RoundIconButton(icon: Icons.close, tooltip: 'Remove photo', onPressed: () => setState(() => _photo = null)),
                  ),
                ]),
              const SizedBox(height: 14),
              const NoticeBox(
                text: 'Reports are private by default. Nothing is sent to police.',
                icon: Icons.lock_outline,
                color: AppColors.navy,
                background: AppColors.infoSoft,
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: AppColors.red))),
              if (_progress != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_progress!, key: const Key('report-progress'), textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: BusyButton(label: 'Submit report', onPressed: _send),
          ),
        ]),
      );
}

/// "Thank you" after a report is sent (design 50).
class _ReportSent extends StatelessWidget {
  const _ReportSent();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(children: [
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(color: AppColors.greenSoft, borderRadius: BorderRadius.circular(28)),
                    child: const Icon(Icons.check, size: 52, color: AppColors.green),
                  ),
                  const SizedBox(height: 22),
                  const Text('Thank you', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 10),
                  const Text('Your report will appear after our team checks it.',
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 18, color: AppColors.muted, height: 1.4)),
                ]),
              ),
              FilledButton(key: const Key('back-to-community'), onPressed: () => Navigator.pop(context), child: const Text('Back to community')),
              const SizedBox(height: 12),
              OutlinedButton(
                key: const Key('see-my-reports'),
                onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const MyReportsScreen())),
                child: const Text('See my reports'),
              ),
            ]),
          ),
        ),
      );
}

class MyReportsScreen extends StatelessWidget {
  const MyReportsScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('My reports')),
        body: FutureBuilder<List<CommunityPost>>(
          future: AppScope.read(context).api.myCommunityReports(),
          builder: (context, snap) {
            if (snap.hasError) return const Center(child: Text('Could not load your reports.'));
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            final list = [...snap.data!]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
            return ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 32), children: [
              if (list.isEmpty) const AppCard(child: EmptyState(icon: Icons.inbox_outlined, text: 'You have not sent a report yet.')),
              if (list.isNotEmpty)
                MenuGroup(children: [
                  for (final p in list)
                    MenuRow(
                      icon: Icons.warning_amber_rounded,
                      title: (postCategories[p.category] ?? postCategories['other']!).$1,
                      subtitle: '${p.area}. ${DateFormat('d MMM').format(p.createdAt.toLocal())}',
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        PostCard.statusPill(p.status ?? 'pending'),
                        const SizedBox(width: 6),
                        const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 26),
                      ]),
                      onTap: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: AppColors.cream,
                        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
                        builder: (_) => SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: PostCard(post: p))),
                      ),
                    ),
                ]),
            ]);
          },
        ),
      );
}
