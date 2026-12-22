/// The look of Wasla on the phone (design/ui-v2): soft colour blobs under frosted cards.
/// Nothing here blurs live except the bottom bar, to stay light on a modest phone.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.background, required this.ink, required this.mute, required this.card, required this.chip,
    required this.edge, required this.track, required this.accent, required this.ok, required this.danger,
    required this.glass, required this.blobA, required this.blobB, required this.blobC,
  });
  final Color background, ink, mute, card, chip, edge, track, accent, ok, danger, glass, blobA, blobB, blobC;

  static const light = Palette(
    background: Color(0xFFEAF2F7), ink: Color(0xFF0D2433), mute: Color(0xFF45606F), card: Color(0xB3FFFFFF),
    chip: Color(0xD9FFFFFF), edge: Color(0xE6FFFFFF), track: Color(0x1F0D3C5A), accent: Color(0xFF00589F),
    ok: Color(0xFF08704A), danger: Color(0xFFB3261E), glass: Color(0x99FFFFFF),
    blobA: Color(0x52009696), blobB: Color(0x470082FF), blobC: Color(0x2E786EE6),
  );
  static const dark = Palette(
    background: Color(0xFF08161E), ink: Color(0xFFEEF6FA), mute: Color(0xFF9FB6C4), card: Color(0xAD1C3746),
    chip: Color(0x17FFFFFF), edge: Color(0x1FFFFFFF), track: Color(0x24FFFFFF), accent: Color(0xFF7CC0FF),
    ok: Color(0xFF5FD9A3), danger: Color(0xFFFF9A8F), glass: Color(0x99142C3A),
    blobA: Color(0x73007882), blobB: Color(0x66006EE6), blobC: Color(0x385A50BE),
  );

  static Palette of(BuildContext context) => Theme.of(context).extension<Palette>() ?? light;

  @override
  Palette copyWith() => this;
  @override
  Palette lerp(Palette? other, double t) => t < 0.5 || other == null ? this : other;
}

const brandStart = Color(0xFF005764);
const brandEnd = Color(0xFF0082FF);
/// A little darker at the bright end, so white text on it stays readable.
const brandFill = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [brandStart, Color(0xFF006FD9)]);
const brandGradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [brandStart, brandEnd]);

ThemeData waslaTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? Palette.dark : Palette.light;
  final scheme = ColorScheme.fromSeed(seedColor: brandStart, brightness: brightness).copyWith(
    primary: brightness == Brightness.dark ? p.accent : brandStart,
    secondary: brandEnd,
    surface: p.background,
    onSurface: p.ink,
    onSurfaceVariant: p.mute,
    error: p.danger,
  );
  const stadium = StadiumBorder();
  const label = TextStyle(fontFamily: 'Roboto', fontSize: 14, fontWeight: FontWeight.w600);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    extensions: [p],
    scaffoldBackgroundColor: p.background,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent, foregroundColor: p.ink, elevation: 0, scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontFamily: 'Roboto', color: p.ink, fontSize: 22, fontWeight: FontWeight.w700),
      systemOverlayStyle: _overlay(brightness),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(
      minimumSize: const Size(48, 48), shape: stadium, textStyle: label,
      backgroundColor: brandStart, foregroundColor: Colors.white,
    )),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 48), shape: stadium, textStyle: label,
      backgroundColor: p.chip, foregroundColor: p.ink, side: BorderSide(color: p.edge),
    )),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(
      minimumSize: const Size(48, 48), shape: stadium, textStyle: label, foregroundColor: p.accent,
    )),
    switchTheme: SwitchThemeData(
      trackColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? const Color(0xFF0A74D8) : p.track),
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: EdgeInsets.zero, horizontalTitleGap: 13,
      titleTextStyle: TextStyle(fontFamily: 'Roboto', color: p.ink, fontSize: 15, fontWeight: FontWeight.w700),
      subtitleTextStyle: TextStyle(fontFamily: 'Roboto', color: p.mute, fontSize: 12.5, height: 1.4),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    progressIndicatorTheme: ProgressIndicatorThemeData(linearTrackColor: p.track, color: brandEnd),
  );
}

SystemUiOverlayStyle _overlay(Brightness brightness) {
  final icons = brightness == Brightness.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent, statusBarIconBrightness: icons, statusBarBrightness: brightness,
    systemNavigationBarColor: Colors.transparent, systemNavigationBarIconBrightness: icons,
  );
}

/// The background of every screen. Painted once: it does not move with the content.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: _overlay(Theme.of(context).brightness),
    child: Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(painter: _BlobPainter(Palette.of(context)))),
      child,
    ]),
  );
}

class _BlobPainter extends CustomPainter {
  const _BlobPainter(this.p);
  final Palette p;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = p.background);
    void blob(Color color, Offset center, double radius) {
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(center, radius, Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(rect));
    }
    blob(p.blobA, Offset.zero, size.width * 0.95);
    blob(p.blobB, Offset(size.width, size.height * 0.7), size.width * 1.05);
    blob(p.blobC, Offset(size.width, 0), size.width * 0.75);
  }
  @override
  bool shouldRepaint(_BlobPainter old) => old.p != p;
}

/// A frosted card: translucent with a thin light border.
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: p.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24), side: BorderSide(color: p.edge)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(width: double.infinity, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.colors = const [brandStart, brandEnd], this.size = 44});
  final IconData icon;
  final List<Color> colors;
  final double size;
  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: Container(
    width: size, height: size,
    decoration: BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
      borderRadius: BorderRadius.circular(size * 0.32),
    ),
    child: Icon(icon, color: Colors.white, size: size * 0.52),
  ));
}

/// An icon, a title and a line under it: the top of most cards.
class CardHeader extends StatelessWidget {
  const CardHeader({super.key, required this.icon, required this.title, this.subtitle, this.colors = const [brandStart, brandEnd], this.trailing});
  final IconData icon;
  final String title;
  final String? subtitle;
  final List<Color> colors;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Row(children: [
      IconTile(icon, colors: colors),
      const SizedBox(width: 13),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: p.ink)),
        if (subtitle != null) Text(subtitle!, style: TextStyle(fontSize: 12.5, height: 1.4, color: p.mute)),
      ])),
      ?trailing,
    ]);
  }
}

class PageTitle extends StatelessWidget {
  const PageTitle({super.key, required this.title, required this.subtitle});
  final String title, subtitle;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(subtitle, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: p.mute)),
        Semantics(header: true, child: Text(title, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -0.8, color: p.ink))),
      ]),
    );
  }
}

/// The main action of a screen or card: the brand gradient.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.onPressed, required this.label, this.icon});
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(gradient: brandFill, shape: StadiumBorder()),
    child: FilledButton(
      style: FilledButton.styleFrom(backgroundColor: Colors.transparent, shadowColor: Colors.transparent),
      onPressed: onPressed,
      child: _ButtonLabel(icon: icon, label: label),
    ),
  );
}

/// The quieter action: a light chip.
class ChipButton extends StatelessWidget {
  const ChipButton({super.key, required this.onPressed, required this.label, this.icon, this.color});
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;
  final Color? color;
  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: color == null ? null : OutlinedButton.styleFrom(foregroundColor: color),
    onPressed: onPressed,
    child: _ButtonLabel(icon: icon, label: label),
  );
}

class _ButtonLabel extends StatelessWidget {
  const _ButtonLabel({this.icon, required this.label});
  final IconData? icon;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 9)],
      Flexible(child: Text(label, textAlign: TextAlign.center)),
    ],
  );
}

/// A Mac and a phone linked together, drawn in the 360×170 space of the mockup.
class LinkIllustration extends StatelessWidget {
  const LinkIllustration({super.key, required this.width, this.linked = true});
  final double width;
  final bool linked;
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: linked ? 'A Mac and a phone linked together' : 'A Mac and a phone waiting to link',
    child: CustomPaint(size: Size(width, width * 170 / 360), painter: _LinkPainter(linked)),
  );
}

class _LinkPainter extends CustomPainter {
  const _LinkPainter(this.linked);
  final bool linked;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 360);
    Paint fill(Color color) => Paint()..color = color;
    void box(double x, double y, double w, double h, double r, Paint paint) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)), paint);
    Paint screen(Rect rect) => Paint()..shader = brandGradient.createShader(rect);
    canvas.drawOval(const Rect.fromLTWH(15, 143, 330, 18), fill(const Color(0x1F0B4A6E)));
    box(18, 30, 178, 108, 12, fill(const Color(0xFF0D2B3A)));
    box(25, 37, 164, 94, 6, screen(const Rect.fromLTWH(25, 37, 164, 94)));
    canvas.drawPath(Path()..moveTo(4, 138)..lineTo(210, 138)..lineTo(200, 148)..lineTo(14, 148)..close(), fill(const Color(0xFFB9CCD8)));
    box(42, 56, 70, 56, 8, fill(const Color(0x38FFFFFF)));
    box(120, 56, 52, 24, 8, fill(const Color(0x59FFFFFF)));
    box(120, 88, 52, 24, 8, fill(const Color(0x2EFFFFFF)));
    box(272, 18, 70, 132, 16, fill(const Color(0xFF0D2B3A)));
    box(277, 23, 60, 122, 11, screen(const Rect.fromLTWH(277, 23, 60, 122)));
    box(285, 42, 44, 30, 7, fill(const Color(0x4DFFFFFF)));
    box(285, 80, 44, 16, 6, fill(const Color(0x33FFFFFF)));
    box(285, 102, 44, 16, 6, fill(const Color(0x33FFFFFF)));
    void dashed(Path path, Color color) {
      final paint = Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 3..strokeCap = StrokeCap.round;
      for (final metric in path.computeMetrics()) {
        for (var at = 0.0; at < metric.length; at += 10) {
          canvas.drawPath(metric.extractPath(at, at + 2), paint);
        }
      }
    }
    dashed(Path()..moveTo(200, 76)..cubicTo(222, 58, 246, 58, 266, 76), const Color(0xFF3AA0FF));
    dashed(Path()..moveTo(266, 100)..cubicTo(244, 118, 220, 118, 200, 100), const Color(0xFF1FB6A6));
    canvas.drawCircle(const Offset(233, 88), 15, fill(Colors.white));
    // A tick when the two are linked, a dash while waiting.
    final mark = Paint()
      ..color = linked ? const Color(0xFF0A7A52) : const Color(0xFF77661D)
      ..style = PaintingStyle.stroke..strokeWidth = 3..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linked ? (Path()..moveTo(226, 88)..lineTo(231, 93)..lineTo(240, 83)) : (Path()..moveTo(226, 88)..lineTo(240, 88)), mark);
  }
  @override
  bool shouldRepaint(_LinkPainter old) => old.linked != linked;
}
