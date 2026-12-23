/// The look of Wasla on the phone (design/ui-v3): Material 3, grouped the way One UI groups.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

ThemeData waslaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color pick(int light, int night) => Color(dark ? night : light);
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF0B57D0), brightness: brightness).copyWith(
    primary: pick(0xFF0B57D0, 0xFFA8C7FA),
    onPrimary: pick(0xFFFFFFFF, 0xFF062E6F),
    secondaryContainer: pick(0xFFD3E3FD, 0xFF0842A0),
    onSecondaryContainer: pick(0xFF041E49, 0xFFD3E3FD),
    surface: pick(0xFFF2F2F4, 0xFF000000),
    surfaceContainer: pick(0xFFFFFFFF, 0xFF17171A),
    onSurface: pick(0xFF111216, 0xFFF1F1F4),
    onSurfaceVariant: pick(0xFF5F6368, 0xFFA9ABB2),
    outlineVariant: pick(0xFFE4E4E8, 0xFF2C2C31),
    error: pick(0xFFB3261E, 0xFFF2B8B5),
    tertiary: pick(0xFF146C2E, 0xFF6DD58C),
  );
  const button = TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface, foregroundColor: scheme.onSurface, elevation: 0, scrolledUnderElevation: 0, centerTitle: false,
      titleTextStyle: TextStyle(fontFamily: 'Roboto', color: scheme.onSurface, fontSize: 20, fontWeight: FontWeight.w600),
      systemOverlayStyle: overlayFor(scheme),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 40), textStyle: button)),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(48, 40), padding: const EdgeInsets.symmetric(horizontal: 8), textStyle: button)),
    navigationBarTheme: NavigationBarThemeData(
      height: 80, backgroundColor: scheme.surfaceContainer, indicatorColor: scheme.secondaryContainer, surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    progressIndicatorTheme: ProgressIndicatorThemeData(linearTrackColor: scheme.outlineVariant),
  );
}

SystemUiOverlayStyle overlayFor(ColorScheme scheme) {
  final icons = scheme.brightness == Brightness.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent, statusBarIconBrightness: icons, statusBarBrightness: scheme.brightness,
    systemNavigationBarColor: scheme.surfaceContainer, systemNavigationBarIconBrightness: icons,
  );
}

/// A text reads in the direction of its first letter, whatever the interface around it.
TextDirection directionOf(String text) {
  for (final rune in text.runes) {
    // The left-to-right mark, put before a file name.
    if (rune == 0x200E) return TextDirection.ltr;
    if ((rune >= 0x0590 && rune <= 0x08FF) || (rune >= 0xFB1D && rune <= 0xFDFF) || (rune >= 0xFE70 && rune <= 0xFEFF)) return TextDirection.rtl;
    if ((rune >= 0x41 && rune <= 0x5A) || (rune >= 0x61 && rune <= 0x7A) || (rune >= 0xC0 && rune <= 0x58F)) return TextDirection.ltr;
  }
  return TextDirection.ltr;
}

/// A name, a message or a file from outside the app.
class BidiText extends StatelessWidget {
  const BidiText(this.text, {super.key, this.style, this.maxLines});
  final String text;
  final TextStyle? style;
  final int? maxLines;
  @override
  Widget build(BuildContext context) => Text(text, style: style, maxLines: maxLines, textDirection: directionOf(text), textAlign: TextAlign.left, overflow: maxLines == null ? null : TextOverflow.ellipsis);
}

/// The large title at the top of a tab.
class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.subtitle});
  final String title;
  final Widget? subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 44, 12, 18),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Semantics(header: true, child: Text(title, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600, height: 1.15))),
      if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 4), child: DefaultTextStyle.merge(style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant), child: subtitle!)),
    ]),
  );
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
    child: Semantics(header: true, child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant))),
  );
}

/// A rounded group of rows with lines between them.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) Divider(height: 1, thickness: 1, indent: 18, endIndent: 18, color: Theme.of(context).colorScheme.outlineVariant),
          child,
        ],
      ]),
    ),
  );
}

class ListRow extends StatelessWidget {
  const ListRow({super.key, this.icon, this.leading, required this.title, this.subtitle, this.trailing, this.onTap, this.titleLines, this.subtitleColor});
  final IconData? icon;
  final Widget? leading, trailing;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final int? titleLines;
  final Color? subtitleColor;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(children: [
            if (icon != null) ...[Icon(icon, size: 22, color: scheme.onSurfaceVariant), const SizedBox(width: 16)],
            if (leading != null) ...[leading!, const SizedBox(width: 16)],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              BidiText(title, maxLines: titleLines, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
              if (subtitle != null) BidiText(subtitle!, style: TextStyle(fontSize: 13, height: 1.35, color: subtitleColor ?? scheme.onSurfaceVariant)),
            ])),
            if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          ]),
        ),
      ),
    );
  }
}

/// A row with a switch; the whole row toggles it.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.icon, required this.title, required this.subtitle, required this.value, this.onChanged});
  final IconData icon;
  final String title, subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => MergeSemantics(child: ListRow(
    icon: icon, title: title, subtitle: subtitle,
    trailing: Switch(value: value, onChanged: onChanged),
    onTap: onChanged == null ? null : () => onChanged!(!value),
  ));
}

/// The small "Allow" at the end of a setup row.
class AllowButton extends StatelessWidget {
  const AllowButton({super.key, required this.onPressed});
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) => FilledButton.tonal(onPressed: onPressed, child: const Text('Allow'));
}
