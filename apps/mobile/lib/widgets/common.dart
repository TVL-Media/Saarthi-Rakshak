import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../theme.dart';

/// A white rounded card as in the design.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.color, this.onTap});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: const BorderSide(color: AppColors.line, width: 0.8),
    );
    // The card colour is the Material itself, so the tap ripple shows on top of it (a tap that
    // shows nothing makes people tap again). A very soft shadow lifts it off the cream page.
    return Material(
      color: color ?? AppColors.card,
      shape: shape,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? Padding(padding: padding, child: child)
          : InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}

/// Small grey caps label ("NEXT JOURNEY").
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, color: AppColors.muted, fontWeight: FontWeight.w700),
        ),
      );
}

/// Title row of a bottom-bar tab (History, Guardians, Settings): the same height and left edge
/// on every tab, with an optional button on the right.
class TabHeader extends StatelessWidget {
  const TabHeader(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            height: 48,
            child: Row(children: [
              Expanded(
                child: Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.1, letterSpacing: -0.4)),
              ),
              ?trailing,
            ]),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 2),
            Text(subtitle!, style: const TextStyle(fontSize: 15, color: AppColors.muted, height: 1.35)),
          ],
        ]),
      );
}

/// A rounded square with a tinted background and an icon (list rows, notices).
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.color = AppColors.red, this.background, this.size = 40});
  final IconData icon;
  final Color color;
  final Color? background;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background ?? (color == AppColors.red ? AppColors.redSoft : color.withValues(alpha: 0.1)),
          borderRadius: BorderRadius.circular(size * 0.34),
        ),
        child: Icon(icon, color: color, size: size * 0.52),
      );
}

/// A white card holding rows separated by thin lines (Settings, details).
class MenuGroup extends StatelessWidget {
  const MenuGroup({super.key, required this.children, this.label});
  final List<Widget> children;
  final String? label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (label != null) Padding(padding: const EdgeInsets.only(left: 4), child: SectionLabel(label!)),
          AppCard(
            padding: EdgeInsets.zero,
            child: Column(children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const Divider(height: 1, thickness: 1, indent: 76, endIndent: 16, color: AppColors.line),
                children[i],
              ],
            ]),
          ),
        ]),
      );
}

/// One tappable row of a [MenuGroup]: icon tile, title (and subtitle), chevron.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.danger = false,
    this.accent = false,
    this.trailing,
  });

  /// Red icon on a light red tile (places, features) instead of the neutral grey one.
  final bool accent;
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool danger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 58),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
            child: Row(children: [
              IconTile(icon,
                  color: AppColors.red,
                  size: 40,
                  background: AppColors.redSoft),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w600, color: danger ? AppColors.red : AppColors.ink)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13.5, color: AppColors.muted, height: 1.3)),
                  ],
                ]),
              ),
              const SizedBox(width: 8),
              trailing ?? const Icon(Icons.chevron_right, color: Color(0xFF8793A5), size: 22),
            ]),
          ),
        ),
      );
}

/// A small rounded status label ("Arrived safely", "Accepted").
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.color = AppColors.muted});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    // Design pills: soft tint with a darker word ("Accepted", "Invited", "Done", "Needed").
    final bg = color == AppColors.green
        ? AppColors.greenSoft
        : color == AppColors.amber
            ? AppColors.amberSoft
            : color == AppColors.red
                ? AppColors.redSoft
                : color.withValues(alpha: 0.1);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(text, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w600)),
    );
  }
}

/// A coloured notice box with an icon (warnings, the "not 24/7" line, tips).
class NoticeBox extends StatelessWidget {
  const NoticeBox({super.key, required this.text, this.icon = Icons.info_outline, this.color = AppColors.amber, this.background = AppColors.amberSoft});
  final String text;
  final IconData icon;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 14, fontWeight: FontWeight.w400, height: 1.4))),
        ]),
      );
}

/// A big title + grey subtitle at the top of a screen.
class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700, height: 1.15, letterSpacing: -0.5)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, style: const TextStyle(fontSize: 15, color: AppColors.muted, height: 1.35)),
          ],
        ],
      );
}

/// A filled button that shows a spinner while [onPressed] runs.
class BusyButton extends StatefulWidget {
  const BusyButton({super.key, required this.label, required this.onPressed, this.color, this.icon});
  final String label;
  final Future<void> Function()? onPressed;
  final Color? color;
  final IconData? icon;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.color == null ? null : FilledButton.styleFrom(backgroundColor: widget.color);
    final child = _busy
        ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
        : FittedBox(
            fit: BoxFit.scaleDown, // a long label shrinks a little instead of being cut off
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(widget.label, maxLines: 1),
              if (widget.icon != null) ...[const SizedBox(width: 8), Icon(widget.icon, size: 20)],
            ]),
          );
    return FilledButton(
      style: style,
      onPressed: widget.onPressed == null || _busy
          ? null
          : () async {
              setState(() => _busy = true);
              try {
                await widget.onPressed!();
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
      child: child,
    );
  }
}

/// Shows an error from the server (or any exception) at the bottom.
void showError(BuildContext context, Object error) {
  // Not from the server: say what failed in the app, so it can be reported and fixed.
  if (error is! ApiException) debugPrint('App error: $error');
  final text = error is ApiException
      ? error.message
      : 'Something went wrong in the app (${error.runtimeType}). Please try again.';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

void showInfo(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// Yes / no question as a bottom sheet (design: "Log out?", "Send a test SOS?"); returns true for yes.
Future<bool> confirm(BuildContext context, String title, String message, {String yes = 'Yes', bool danger = false, String no = 'Cancel'}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AppColors.cream,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 26, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
          const SizedBox(height: 8),
          Text(message, style: const TextStyle(fontSize: 17, color: AppColors.muted, height: 1.35)),
          const SizedBox(height: 18),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
          const SizedBox(height: 10),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => Navigator.pop(c, false),
              child: SizedBox(height: 54, child: Center(child: Text(no, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
            ),
          ),
        ]),
      ),
    ),
  );
  return ok ?? false;
}

/// A choice pill in the History filter style (red when chosen), for picking one of a few options.
class PillChoice extends StatelessWidget {
  const PillChoice({super.key, required this.label, required this.selected, required this.onSelected, this.icon});
  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => ChoiceChip(
        avatar: icon == null ? null : Icon(icon, size: 20, color: selected ? Colors.white : AppColors.ink),
        label: Text(label),
        selected: selected,
        selectedColor: AppColors.navy,
        backgroundColor: Colors.white,
        side: BorderSide(color: selected ? AppColors.navy : Colors.white),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        labelStyle: TextStyle(color: selected ? Colors.white : AppColors.ink, fontWeight: FontWeight.w600, fontSize: 14.5),
        showCheckmark: false,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        onSelected: onSelected,
      );
}

/// Empty state with an icon.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: Column(children: [
          Icon(icon, size: 48, color: AppColors.muted),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted, fontSize: 16)),
        ]),
      );
}

/// Round avatar with initials.
class Initials extends StatelessWidget {
  const Initials(this.name, {super.key, this.size = 48});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final text = parts.isEmpty ? '?' : parts.take(2).map((p) => p.characters.first.toUpperCase()).join();
    // Design: deep navy, maroon and slate-blue discs with white letters.
    const palette = [Color(0xFF10213B), Color(0xFF8A2434), Color(0xFF3F5277), Color(0xFF1F6F5C), Color(0xFF6B3F7A)];
    final bg = palette[name.codeUnits.fold<int>(0, (a, b) => a + b) % palette.length];
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: bg,
      child: Text(text, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.34)),
    );
  }
}

/// White round icon button (design: menu, bell and back buttons at the top of a screen).
class RoundIconButton extends StatelessWidget {
  const RoundIconButton({super.key, required this.icon, required this.onPressed, this.tooltip});
  final IconData icon;
  final VoidCallback onPressed;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: const CircleBorder(),
        elevation: 0.5,
        shadowColor: Colors.black26,
        child: IconButton(
          tooltip: tooltip,
          icon: Icon(icon, color: AppColors.ink, size: 24),
          onPressed: onPressed,
        ),
      );
}

/// The user's photo: the copy on this phone first, then the one on the server, else initials.
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.name, this.photoUrl, this.localPhoto, this.size = 56});
  final String name;
  final String? photoUrl;
  final Uint8List? localPhoto;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (localPhoto != null) return CircleAvatar(radius: size / 2, backgroundImage: MemoryImage(localPhoto!));
    if (photoUrl != null) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: AppColors.redSoft,
        backgroundImage: NetworkImage(photoUrl!),
        onBackgroundImageError: (_, _) {},
      );
    }
    return Initials(name, size: size);
  }
}

/// Bold label above a form field, as in the designs ("Full name", "Where").
class FormLabel extends StatelessWidget {
  const FormLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: AppColors.ink)),
      );
}
