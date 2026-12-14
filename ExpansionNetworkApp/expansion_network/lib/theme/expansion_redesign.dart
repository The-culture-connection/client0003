import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'expansion_redesign_icons.dart';

/// Expansion redesign kit — a token-for-token port of
/// `Expansion-Redesign-Mockup.html` (its `:root` variables and component CSS).
/// Every number below is the mockup's; comments name the CSS rule it came from.
/// Used by the Expansion app's screens only (not Conference / Mortarverse).
abstract final class Xr {
  // ---- :root -------------------------------------------------------------
  static const String font = 'Poppins';
  static const Color accent = Color(0xFFE41A28); // --accent
  static const Color alert = Color(0xFFFF3B47); // --alert
  static const Color accentText = Color(0xFFFF8B95); // --accent-text
  static const Color panelBorder = Color(0x42FFFFFF); // rgba(255,255,255,.26)
  static const Color chipBorder = Color(0x33FFFFFF); // rgba(255,255,255,.2)
  static const Color t1 = Colors.white;
  static const Color body = Color(0x9EFFFFFF); // .62
  static const Color muted = Color(0x80FFFFFF); // .5
  static const Color faint = Color(0x73FFFFFF); // .45
  static const Color strong = Color(0xD9FFFFFF); // .85 (section b, tag text)
  static const Color hair = Color(0x1AFFFFFF); // .1 (.hair)
  static const Color rowRule = Color(0x14FFFFFF); // .08 (.list-row border)
  static const Color online = Color(0xFF3DDC84); // .av.on:after
  static const Color green = Color(0xFF7BE3A4); // .kv b.g, "online" text
  static const Color gold = Color(0xFFE6DBB4); // event label
  static const Color teal = Color(0xFFC27A4A); // .w-skill (copper: the mockup's teal swapped out — no blue in the app)
  static const Color tealText = Color(0xFFF2C9A0); // skill label (warm, matches copper)

  static const double rPanel = 22; // --r-panel
  static const double rChip = 16; // --r-chip
  static const double rCtl = 15; // --r-ctl
  static const double gutter = 20; // .view padding-x

  /// Bottom padding for scrolling content under the floating chrome. The
  /// mockup's `.view` uses 120px, which clears the tab bar but leaves the
  /// last row under the "+" FAB (bottom 102 + 56 tall); 180 clears both.
  static const double tabClearance = 180;

  /// Top padding of `.view` below the status bar (54px in the 844pt frame,
  /// of which ~46 is the status bar): 8px under the safe area.
  static const double viewTop = 8;

  // ---- gradients ---------------------------------------------------------
  /// CSS `linear-gradient(<deg>…)` direction as Flutter alignments.
  static (Alignment, Alignment) cssAngle(double deg) {
    final r = deg * math.pi / 180;
    final dx = math.sin(r), dy = -math.cos(r);
    return (Alignment(-dx, -dy), Alignment(dx, dy));
  }

  static LinearGradient linear(double deg, List<Color> colors, [List<double>? stops]) {
    final (b, e) = cssAngle(deg);
    return LinearGradient(begin: b, end: e, colors: colors, stops: stops);
  }

  /// --panel: linear-gradient(155deg, rgba(255,255,255,.075), rgba(255,255,255,.012))
  static final LinearGradient panel = linear(155, const [Color(0x13FFFFFF), Color(0x03FFFFFF)]);

  /// --chip: linear-gradient(155deg, rgba(255,255,255,.06), rgba(255,255,255,.012))
  static final LinearGradient chip = linear(155, const [Color(0x0FFFFFFF), Color(0x03FFFFFF)]);

  // ---- type --------------------------------------------------------------
  static const TextStyle wordmark = TextStyle(fontFamily: font, fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: 2, color: t1);
  static const TextStyle headline = TextStyle(fontFamily: font, fontSize: 27, height: 1.15, fontWeight: FontWeight.w600, color: t1);
  static const TextStyle h2 = TextStyle(fontFamily: font, fontSize: 21, height: 1.2, fontWeight: FontWeight.w600, color: t1);
  static const TextStyle eyebrow = TextStyle(fontFamily: font, fontSize: 10, fontWeight: FontWeight.w500, fontStyle: FontStyle.italic, letterSpacing: 2.2, color: accentText);
  static const TextStyle sectionTitle = TextStyle(fontFamily: font, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 2.6, color: strong);
  static const TextStyle sectionHint = TextStyle(fontFamily: font, fontSize: 10.5, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, color: faint);
  static const TextStyle bodyText = TextStyle(fontFamily: font, fontSize: 12.5, height: 1.5, fontWeight: FontWeight.w300, color: body);
  static const TextStyle caption = TextStyle(fontFamily: font, fontSize: 10.5, fontWeight: FontWeight.w300, fontStyle: FontStyle.italic, color: faint);

  /// `.caption` with `font-style:normal`, as the mockup uses it for meta lines.
  static const TextStyle captionPlain = TextStyle(fontFamily: font, fontSize: 10.5, fontWeight: FontWeight.w300, color: faint);
  static const TextStyle serifCap = TextStyle(fontFamily: font, fontSize: 12, fontWeight: FontWeight.w500, fontStyle: FontStyle.italic, letterSpacing: 2, color: strong);
  static const TextStyle backTitle = TextStyle(fontFamily: font, fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 0.5, color: t1);
  static const TextStyle listTitle = TextStyle(fontFamily: font, fontSize: 13.5, fontWeight: FontWeight.w500, color: t1);
  static const TextStyle listSub = TextStyle(fontFamily: font, fontSize: 11, fontWeight: FontWeight.w300, color: muted);
  static const TextStyle wLabel = TextStyle(fontFamily: font, fontSize: 9, fontWeight: FontWeight.w600, letterSpacing: 1.6);
  static const TextStyle wTitle = TextStyle(fontFamily: font, fontSize: 13.5, height: 1.3, fontWeight: FontWeight.w600, color: t1);
  static const TextStyle wMeta = TextStyle(fontFamily: font, fontSize: 10.5, height: 1.4, fontWeight: FontWeight.w300, color: muted);
  static const TextStyle label = TextStyle(fontFamily: font, fontSize: 10, fontWeight: FontWeight.w600, letterSpacing: 1.6, color: muted);
  static const TextStyle input = TextStyle(fontFamily: font, fontSize: 13.5, fontWeight: FontWeight.w400, color: t1);
  static const TextStyle strongSmall = TextStyle(fontFamily: font, fontSize: 13.5, fontWeight: FontWeight.w500, color: t1);
}

// =========================================================================
// Icons
// =========================================================================

/// One of the mockup's line icons (`I(name, size, stroke)`), default 20px at
/// stroke 1.7 in the ambient text colour.
class XrIcon extends StatelessWidget {
  const XrIcon(this.name, {super.key, this.size = 20, this.stroke = 1.7, this.color, this.glow = false});

  final String name;
  final double size;
  final double stroke;
  final Color? color;

  /// `.tabbar button.on svg{filter:drop-shadow(0 0 6px rgba(228,26,40,.9))}`
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final c = color ?? DefaultTextStyle.of(context).style.color ?? Colors.white;
    final paths = kXrIconPaths[name] ?? '';
    String svg(Color col) {
      final hex = '#${(col.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
      final a = (col.a).toStringAsFixed(3);
      return '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" '
          'stroke="$hex" stroke-opacity="$a" stroke-width="$stroke" stroke-linecap="round" stroke-linejoin="round">'
          '$paths</svg>';
    }

    final icon = SvgPicture.string(svg(c), width: size, height: size);
    if (!glow) return icon;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
          child: SvgPicture.string(svg(const Color(0xE6E41A28)), width: size, height: size),
        ),
        icon,
      ],
    );
  }
}

// =========================================================================
// Background
// =========================================================================

/// `.field` — black with three red radial glows and a sprinkle of stars.
class XrField extends StatelessWidget {
  const XrField({super.key});

  @override
  Widget build(BuildContext context) {
    return const RepaintBoundary(child: CustomPaint(painter: _FieldPainter(), size: Size.infinite));
  }
}

class _FieldPainter extends CustomPainter {
  const _FieldPainter();

  void _glow(Canvas c, Size s, double rx, double ry, double cx, double cy, Color col) {
    // Ellipse via the shader matrix (no canvas scale), centre snapped to a
    // whole pixel: the web renderer drew a 1px seam down the centre column
    // of the scaled gradient.
    final centre = Offset((s.width * cx).roundToDouble(), (s.height * cy).roundToDouble());
    final r = s.width * rx;
    final ky = (s.height * ry) / r;
    final m = Matrix4.identity()
      ..translateByDouble(centre.dx, centre.dy, 0, 1)
      ..scaleByDouble(1, ky, 1, 1)
      ..translateByDouble(-centre.dx, -centre.dy, 0, 1);
    final p = Paint()
      ..shader = ui.Gradient.radial(centre, r, [col, col.withValues(alpha: 0)], [0, 0.7], TileMode.clamp, m.storage);
    c.drawRect(Rect.fromCenter(center: centre, width: r * 2, height: r * 2 * ky), p);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
    _glow(canvas, size, .60, .40, .85, .08, const Color(0x73E41A28));
    _glow(canvas, size, .50, .35, .00, .55, const Color(0x4DA01F10));
    _glow(canvas, size, .70, .45, .60, 1.10, const Color(0x47E41A28));
    // .field:before — opacity .75 over ten 1–1.4px stars.
    const stars = <(double, double, double, double)>[
      (.12, .18, 1, 1), (.72, .12, 1, 1), (.40, .34, 1.2, .9), (.88, .44, 1, 1), (.22, .62, 1, .8),
      (.58, .70, 1.4, 1), (.08, .88, 1, 1), (.92, .82, 1, .7), (.48, .92, 1, 1), (.33, .08, 1, .7),
    ];
    for (final (x, y, r, a) in stars) {
      canvas.drawCircle(
        Offset(size.width * x, size.height * y),
        r,
        Paint()..color = Colors.white.withValues(alpha: a * .75),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FieldPainter oldDelegate) => false;
}

/// A full-screen Expansion page outside the tab shell: field background,
/// safe-area content and an optional bottom [dock] (`.dock`).
class XrPage extends StatelessWidget {
  const XrPage({super.key, required this.child, this.dock, this.bottom, this.resizeToAvoidBottomInset = true});

  final Widget child;

  /// `.dock` content (pinned actions) — wrapped in [XrDock].
  final Widget? dock;

  /// A raw bottom widget (e.g. a chat composer) used instead of [dock].
  final Widget? bottom;
  final bool resizeToAvoidBottomInset;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      body: Stack(
        children: [
          const Positioned.fill(child: XrField()),
          SafeArea(bottom: false, child: child),
          if (dock != null) Positioned(left: 0, right: 0, bottom: 0, child: XrDock(child: dock!)),
          if (bottom != null && dock == null) Positioned(left: 0, right: 0, bottom: 0, child: bottom!),
        ],
      ),
    );
  }
}

/// `.dock` — bottom gradient (transparent → rgba(0,0,0,.92) at 30%),
/// padding 14px 20px 30px.
class XrDock extends StatelessWidget {
  const XrDock({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 14, 20, math.max(30, safe + 8)),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xEB000000)],
          stops: [0, 0.3],
        ),
      ),
      child: child,
    );
  }
}

// =========================================================================
// Surfaces
// =========================================================================

/// `.panel` — glass card, 22 radius, padding 22/22/20; [glow] adds the red
/// orb top-right (`.panel.glow:after`).
class XrPanel extends StatelessWidget {
  const XrPanel({super.key, required this.child, this.glow = false, this.padding = const EdgeInsets.fromLTRB(22, 22, 22, 20), this.onTap});

  final Widget child;
  final bool glow;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rPanel);
    Widget content = Padding(padding: padding, child: child);
    if (onTap != null) {
      content = Material(type: MaterialType.transparency, child: InkWell(onTap: onTap, borderRadius: r, child: content));
    }
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: Xr.panel, borderRadius: r, border: Border.all(color: Xr.panelBorder)),
          child: Stack(
            children: [
              if (glow)
                const Positioned(
                  right: -40,
                  top: -50,
                  child: IgnorePointer(
                    child: SizedBox(
                      width: 200,
                      height: 200,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(colors: [Color(0x8CE41A28), Color(0x00E41A28)], stops: [0, .7]),
                        ),
                      ),
                    ),
                  ),
                ),
              content,
            ],
          ),
        ),
      ),
    );
  }
}

/// `.chip` — small glass card, 16 radius, padding 13/14.
class XrChip extends StatelessWidget {
  const XrChip({super.key, required this.child, this.padding = const EdgeInsets.symmetric(vertical: 13, horizontal: 14), this.onTap, this.opacity = 1});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rChip);
    Widget w = Container(
      decoration: BoxDecoration(gradient: Xr.chip, borderRadius: r, border: Border.all(color: Xr.chipBorder)),
      padding: padding,
      child: child,
    );
    if (onTap != null) {
      w = Material(type: MaterialType.transparency, child: InkWell(onTap: onTap, borderRadius: r, child: w));
    }
    return opacity == 1 ? w : Opacity(opacity: opacity, child: w);
  }
}

/// `.hair` — 1px rule at white .1 with 16px margins.
class XrHair extends StatelessWidget {
  const XrHair({super.key, this.margin = const EdgeInsets.symmetric(vertical: 16)});
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Container(height: 1, margin: margin, color: Xr.hair);
}

// =========================================================================
// Type helpers
// =========================================================================

/// `.eyebrow` (uppercase italic accent-text); [dot] adds the glowing alert dot.
class XrEyebrow extends StatelessWidget {
  const XrEyebrow(this.text, {super.key, this.dot = false, this.color, this.center = false});
  final String text;
  final bool dot;
  final Color? color;
  final bool center;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
      mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        if (dot) ...[
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Xr.alert,
              boxShadow: [BoxShadow(color: Xr.alert, blurRadius: 8)],
            ),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(child: Text(text.toUpperCase(), style: Xr.eyebrow.copyWith(color: color))),
      ],
    );
  }
}

/// `.section` — uppercase title with an optional italic trailing hint;
/// margin 26 top / 12 bottom.
class XrSection extends StatelessWidget {
  const XrSection(this.title, {super.key, this.hint, this.onHint, this.margin = const EdgeInsets.only(top: 26, bottom: 12)});
  final String title;
  final String? hint;
  final VoidCallback? onHint;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: Text(title.toUpperCase(), style: Xr.sectionTitle)),
          if (hint != null)
            GestureDetector(
              onTap: onHint,
              behavior: HitTestBehavior.opaque,
              child: Padding(padding: const EdgeInsets.only(left: 10), child: Text(hint!, style: Xr.sectionHint)),
            ),
        ],
      ),
    );
  }
}

/// `.serif-cap` — italic uppercase sub-heading, margin 24 top / 10 bottom.
class XrSerifCap extends StatelessWidget {
  const XrSerifCap(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 10),
      child: Row(
        children: [
          Expanded(child: Text(text.toUpperCase(), style: Xr.serifCap)),
          ?trailing,
        ],
      ),
    );
  }
}

/// `.lbl` — form field label, margin 16 top / 7 bottom.
class XrLabel extends StatelessWidget {
  const XrLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 7),
        child: Text(text.toUpperCase(), style: Xr.label),
      );
}

// =========================================================================
// Buttons
// =========================================================================

enum XrPillKind {
  /// `.pill` — outlined, white .55 border, dark fill, red under-glow.
  outline,

  /// `.pill.solid` — accent fill.
  solid,

  /// `.pill.ghost` — chip-border outline, no glow.
  ghost,

  /// `.pill.white` — white fill, black text.
  white,
}

/// `.pill` button family. [small] is `.pill.sm`, [block] is full width.
class XrPill extends StatelessWidget {
  const XrPill({
    super.key,
    required this.label,
    this.onPressed,
    this.kind = XrPillKind.solid,
    this.small = false,
    this.block = false,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final XrPillKind kind;
  final bool small;
  final bool block;

  /// Leading mockup icon name.
  final String? icon;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !busy;
    final fg = kind == XrPillKind.white ? Colors.black : Colors.white;
    final (Color bg, Color border, List<BoxShadow> shadow) = switch (kind) {
      XrPillKind.solid => (
          Xr.accent,
          Xr.accent,
          small ? const <BoxShadow>[] : const [BoxShadow(color: Color(0xE6E41A28), blurRadius: 30, offset: Offset(0, 10), spreadRadius: -8)],
        ),
      XrPillKind.outline => (
          const Color(0x40000000),
          const Color(0x8CFFFFFF),
          small ? const <BoxShadow>[] : const [BoxShadow(color: Color(0xB3E41A28), blurRadius: 24, offset: Offset(0, 8), spreadRadius: -8)],
        ),
      XrPillKind.ghost => (const Color(0x0AFFFFFF), Xr.chipBorder, const <BoxShadow>[]),
      XrPillKind.white => (Colors.white, Colors.white, const <BoxShadow>[]),
    };
    final text = Text(
      label.toUpperCase(),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontFamily: Xr.font, fontSize: small ? 10.5 : 12, fontWeight: FontWeight.w500, letterSpacing: 1, color: fg),
    );
    final content = Row(
      mainAxisSize: block ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: busy
          ? [SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg))]
          : [
              if (icon != null) ...[XrIcon(icon!, size: small ? 14 : 16, color: fg), const SizedBox(width: 8)],
              Flexible(child: text),
            ],
    );
    final r = BorderRadius.circular(999);
    return Opacity(
      opacity: enabled || busy ? 1 : .4,
      child: Container(
        width: block ? double.infinity : null,
        decoration: BoxDecoration(color: bg, borderRadius: r, border: Border.all(color: border), boxShadow: shadow),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: r,
            onTap: enabled ? onPressed : null,
            child: Padding(
              padding: small ? const EdgeInsets.symmetric(vertical: 8, horizontal: 14) : const EdgeInsets.symmetric(vertical: 13, horizontal: 20),
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}

/// `.icon-btn` — 40×40, radius 14, chip surface; optional red [badge] count
/// or [dot] (only for counts the app really has).
class XrIconButton extends StatelessWidget {
  const XrIconButton({super.key, required this.icon, this.onTap, this.tooltip, this.badge, this.dot = false, this.size = 40, this.round = false, this.filled});

  final String icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final int? badge;
  final bool dot;
  final double size;

  /// Circular variant (composer buttons use `border-radius:50%`).
  final bool round;

  /// Fill override (e.g. accent for the composer send button).
  final Color? filled;

  @override
  Widget build(BuildContext context) {
    final r = round ? BorderRadius.circular(size / 2) : BorderRadius.circular(14);
    final btn = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: filled == null ? Xr.chip : null,
        color: filled,
        borderRadius: r,
        border: Border.all(color: filled ?? Xr.chipBorder),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(borderRadius: r, onTap: onTap, child: Center(child: XrIcon(icon, size: size <= 34 ? 14 : 20))),
      ),
    );
    final showBadge = (badge != null && badge! > 0) || dot;
    final w = !showBadge
        ? btn
        : Stack(
            clipBehavior: Clip.none,
            children: [
              btn,
              Positioned(
                top: -4,
                right: -4,
                child: Container(
                  constraints: BoxConstraints(minWidth: dot ? 10 : 17, minHeight: dot ? 10 : 17),
                  padding: EdgeInsets.symmetric(horizontal: dot ? 0 : 4),
                  decoration: BoxDecoration(
                    color: Xr.alert,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: const [BoxShadow(color: Xr.alert, blurRadius: 10)],
                  ),
                  alignment: Alignment.center,
                  child: dot
                      ? null
                      : Text(
                          badge! > 99 ? '99+' : '$badge',
                          style: const TextStyle(fontFamily: Xr.font, fontSize: 9.5, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                ),
              ),
            ],
          );
    return tooltip == null ? w : Tooltip(message: tooltip!, child: w);
  }
}

/// `.tag` chip — [on] is `.tag.on` (red), [red] is `.tag.red` (accent text).
class XrTag extends StatelessWidget {
  const XrTag(this.label, {super.key, this.on = false, this.red = false, this.icon, this.leading, this.trailing, this.onTap, this.compact = false});

  final String label;
  final bool on;
  final bool red;
  final String? icon;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// Smaller in-card tag (padding 4/9, 10px) as used on For You cards.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final Color border = on ? const Color(0xCCE41A28) : red ? const Color(0x73FF8B95) : Xr.chipBorder;
    final Color bg = on ? const Color(0x38E41A28) : const Color(0x0AFFFFFF);
    final Color fg = on ? Colors.white : red ? Xr.accentText : Xr.strong;
    final r = BorderRadius.circular(999);
    final w = Container(
      padding: compact ? const EdgeInsets.symmetric(vertical: 4, horizontal: 9) : const EdgeInsets.symmetric(vertical: 6, horizontal: 11),
      decoration: BoxDecoration(color: bg, borderRadius: r, border: Border.all(color: border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 6)],
          if (icon != null) ...[XrIcon(icon!, size: 13, color: fg), const SizedBox(width: 6)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontFamily: Xr.font, fontSize: compact ? 10 : 11, color: fg),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ],
      ),
    );
    if (onTap == null) return w;
    return Material(type: MaterialType.transparency, child: InkWell(borderRadius: r, onTap: onTap, child: w));
  }
}

/// `.tags` — wrapping row, 7px gaps.
class XrTags extends StatelessWidget {
  const XrTags({super.key, required this.children, this.center = false});
  final List<Widget> children;
  final bool center;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 7,
        runSpacing: 7,
        alignment: center ? WrapAlignment.center : WrapAlignment.start,
        children: children,
      );
}

// =========================================================================
// Avatars
// =========================================================================

enum XrAvatarSize {
  xs(24, 9),
  sm(30, 10.5),
  md(44, 14),
  lg(84, 26);

  const XrAvatarSize(this.px, this.font);
  final double px;
  final double font;
}

/// `.av` — photo when there is one, else initials on the mockup's per-member
/// two-hue gradient (`AV()`), seeded from [seed] (a uid) so it is stable.
class XrAvatar extends StatelessWidget {
  const XrAvatar({super.key, this.photoUrl, required this.name, this.seed, this.size = XrAvatarSize.md, this.ringBlack = false});

  final String? photoUrl;
  final String name;
  final String? seed;
  final XrAvatarSize size;

  /// `.avs .av` — 2px black border for overlapping stacks.
  final bool ringBlack;

  /// The mockup's HUES pairs.
  static const _hues = <(double, double)>[(350, 20), (330, 355), (28, 350), (15, 345), (40, 10), (10, 40), (340, 5)];

  static String initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1)).toUpperCase();
  }

  static LinearGradient gradientFor(String key) {
    var h = 0;
    for (final c in key.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    final (a, b) = _hues[h % _hues.length];
    return Xr.linear(140, [
      HSLColor.fromAHSL(1, a, .70, .45).toColor(),
      HSLColor.fromAHSL(1, b, .60, .22).toColor(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final url = photoUrl?.trim() ?? '';
    final d = size.px;
    return Container(
      width: d,
      height: d,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: url.isEmpty ? gradientFor(seed ?? name) : null,
        border: Border.all(color: ringBlack ? Colors.black : const Color(0x59FFFFFF), width: ringBlack ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: url.isNotEmpty
          ? CachedNetworkImage(
              imageUrl: url,
              width: d,
              height: d,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => _Initials(name: name, size: size),
            )
          : _Initials(name: name, size: size),
    );
  }
}

class _Initials extends StatelessWidget {
  const _Initials({required this.name, required this.size});
  final String name;
  final XrAvatarSize size;

  @override
  Widget build(BuildContext context) => Text(
        XrAvatar.initials(name),
        style: TextStyle(fontFamily: Xr.font, fontSize: size.font, fontWeight: FontWeight.w600, color: Colors.white),
      );
}

/// `.avs` — overlapping avatar stack (−8px overlap, black rings).
class XrAvatarStack extends StatelessWidget {
  const XrAvatarStack({super.key, required this.avatars, this.size = XrAvatarSize.xs});

  /// (photoUrl, name, seed)
  final List<(String?, String, String?)> avatars;
  final XrAvatarSize size;

  @override
  Widget build(BuildContext context) {
    final d = size.px;
    final n = avatars.length;
    if (n == 0) return const SizedBox.shrink();
    return SizedBox(
      width: d + (n - 1) * (d - 8),
      height: d,
      child: Stack(
        children: [
          for (var i = 0; i < n; i++)
            Positioned(
              left: i * (d - 8),
              child: XrAvatar(photoUrl: avatars[i].$1, name: avatars[i].$2, seed: avatars[i].$3, size: size, ringBlack: true),
            ),
        ],
      ),
    );
  }
}

// =========================================================================
// Navigation pieces
// =========================================================================

/// `.back` — back icon button, centred title, optional trailing (40px slot).
class XrBackBar extends StatelessWidget {
  const XrBackBar({super.key, this.title = '', this.onBack, this.trailing, this.backIcon = 'back', this.titleWidget});

  /// What the default back does when there is nothing to pop (a screen opened
  /// from a notification or deep link). Set once at start-up to return to the
  /// Expansion app; the kit itself knows nothing about routes or auth.
  static void Function(BuildContext context)? fallback;

  static void _defaultBack(BuildContext context) {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
    } else {
      fallback?.call(context);
    }
  }

  final String title;
  final Widget? titleWidget;
  final VoidCallback? onBack;
  final Widget? trailing;

  /// `x` for full-screen composers.
  final String backIcon;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        children: [
          XrIconButton(
            icon: backIcon,
            tooltip: backIcon == 'x' ? 'Close' : 'Back',
            onTap: onBack ?? () => _defaultBack(context),
          ),
          Expanded(child: titleWidget ?? Text(title, textAlign: TextAlign.center, style: Xr.backTitle, maxLines: 1, overflow: TextOverflow.ellipsis)),
          trailing ?? const SizedBox(width: 40),
        ],
      ),
    );
  }
}

/// `.search` pill — 42 tall. With [controller] it is a real field; with only
/// [onTap] it is a button that opens search elsewhere.
class XrSearchField extends StatelessWidget {
  const XrSearchField({super.key, this.controller, this.hint = 'Search', this.onTap, this.onChanged, this.onSubmitted, this.focusNode, this.autofocus = false});

  final TextEditingController? controller;
  final String hint;
  final VoidCallback? onTap;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(999);
    final inner = Row(
      children: [
        const XrIcon('search', size: 18, color: Xr.muted),
        const SizedBox(width: 9),
        Expanded(
          child: controller == null
              ? Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w300, color: Xr.muted))
              : TextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: autofocus,
                  onChanged: onChanged,
                  onSubmitted: onSubmitted,
                  textInputAction: TextInputAction.search,
                  cursorColor: Xr.accent,
                  style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w300, color: Colors.white),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: hint,
                    hintStyle: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w300, color: Xr.muted),
                  ),
                ),
        ),
      ],
    );
    final box = Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(color: const Color(0x0FFFFFFF), borderRadius: r, border: Border.all(color: Xr.chipBorder)),
      child: inner,
    );
    if (controller != null || onTap == null) return box;
    return Material(type: MaterialType.transparency, child: InkWell(borderRadius: r, onTap: onTap, child: box));
  }
}

/// `.segs` — pill segmented control; the selected segment is white/black.
class XrSegments extends StatelessWidget {
  const XrSegments({super.key, required this.labels, required this.index, required this.onSelect});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0x0DFFFFFF), borderRadius: BorderRadius.circular(999), border: Border.all(color: Xr.chipBorder)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(i),
                child: Semantics(
                  selected: i == index,
                  button: true,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                    decoration: BoxDecoration(color: i == index ? Colors.white : null, borderRadius: BorderRadius.circular(999)),
                    alignment: Alignment.center,
                    child: Text(
                      labels[i],
                      style: TextStyle(fontFamily: Xr.font, fontSize: 11.5, fontWeight: FontWeight.w500, color: i == index ? Colors.black : Xr.muted),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// `.tabs` — uppercase underline tabs with a 2px accent indicator; margin
/// 18 top / 14 bottom.
class XrTabs extends StatelessWidget {
  const XrTabs({super.key, required this.labels, required this.index, required this.onSelect});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 18, bottom: 14),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0x1FFFFFFF)))),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 22),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      border: Border(bottom: BorderSide(color: i == index ? Xr.accent : Colors.transparent, width: 2)),
                    ),
                    child: Text(
                      labels[i].toUpperCase(),
                      style: TextStyle(fontFamily: Xr.font, fontSize: 12, letterSpacing: 1.5, fontWeight: FontWeight.w500, color: i == index ? Colors.white : Xr.muted),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// `.hscroll` — horizontal strip bleeding to the screen edges, 10px gaps.
class XrHScroll extends StatelessWidget {
  const XrHScroll({super.key, required this.children, this.gap = 10, this.height});
  final List<Widget> children;
  final double gap;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final list = ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
      itemCount: children.length,
      separatorBuilder: (_, _) => SizedBox(width: gap),
      itemBuilder: (_, i) => children[i],
    );
    if (height != null) return SizedBox(height: height, child: list);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Xr.gutter),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            children[i],
          ],
        ],
      ),
    );
  }
}

// =========================================================================
// Floating tab bar + FAB (shell)
// =========================================================================

class XrTabItem {
  const XrTabItem({required this.label, required this.icon});
  final String label;

  /// Mockup icon name.
  final String icon;
}

/// `.tabbar` — floating glass bar: inset 14 left/right, 22 from the bottom,
/// 66 tall, radius 26, rgba(14,6,8,.82) + 14px blur.
class XrTabBar extends StatelessWidget {
  const XrTabBar({super.key, required this.items, required this.index, required this.onSelect, this.itemKeys});

  final List<XrTabItem> items;
  final int index;
  final ValueChanged<int> onSelect;
  final List<Key?>? itemKeys;

  /// Distance from the screen bottom to the bar's bottom edge.
  static double bottomInset(BuildContext context) => math.max(22, MediaQuery.paddingOf(context).bottom);

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(26);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          height: 66,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: const Color(0xD10E0608), borderRadius: r, border: Border.all(color: const Color(0x24FFFFFF))),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              for (var i = 0; i < items.length; i++)
                Semantics(
                  selected: i == index,
                  button: true,
                  label: items[i].label,
                  child: GestureDetector(
                    key: itemKeys != null && i < itemKeys!.length ? itemKeys![i] : null,
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelect(i),
                    child: SizedBox(
                      width: 62,
                      height: 66,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          XrIcon(items[i].icon, size: 23, color: i == index ? Xr.accentText : Xr.muted, glow: i == index),
                          const SizedBox(height: 4),
                          Text(
                            items[i].label,
                            style: TextStyle(fontFamily: Xr.font, fontSize: 10.5, color: i == index ? Xr.accentText : Xr.muted),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `.fab` — 56px accent circle with a red glow and a 6px faint ring.
class XrFab extends StatelessWidget {
  const XrFab({super.key, required this.onTap, this.tooltip = 'Create'});
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 56,
        height: 56,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Xr.accent,
          boxShadow: [
            BoxShadow(color: Color(0x1FE41A28), spreadRadius: 6),
            BoxShadow(color: Color(0xF2E41A28), blurRadius: 30, offset: Offset(0, 12), spreadRadius: -6),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          child: InkWell(customBorder: const CircleBorder(), onTap: onTap, child: const Center(child: XrIcon('plus', size: 26, stroke: 2.2, color: Colors.white))),
        ),
      ),
    );
  }
}

// =========================================================================
// Lists & detail pieces
// =========================================================================

/// `.list-row` — 12px vertical padding, hairline under every row but the last.
class XrListRow extends StatelessWidget {
  const XrListRow({super.key, this.leading, required this.title, this.subtitle, this.subtitleWidget, this.trailing, this.onTap, this.last = false, this.alignTop = false, this.titleWidget});

  final Widget? leading;
  final String title;
  final Widget? titleWidget;
  final String? subtitle;
  final Widget? subtitleWidget;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool last;
  final bool alignTop;

  @override
  Widget build(BuildContext context) {
    final row = Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Xr.rowRule))),
      child: Row(
        crossAxisAlignment: alignTop ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                titleWidget ?? Text(title, style: Xr.listTitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (subtitleWidget != null) ...[const SizedBox(height: 2), subtitleWidget!]
                else if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: Xr.listSub, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
        ],
      ),
    );
    if (onTap == null) return row;
    return Material(type: MaterialType.transparency, child: InkWell(onTap: onTap, child: row));
  }
}

/// `.datebadge` — 52 wide month / day (/ weekday) badge.
class XrDateBadge extends StatelessWidget {
  const XrDateBadge({super.key, required this.date, this.showWeekday = false});
  final DateTime date;
  final bool showWeekday;

  static const _mon = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
  static const _dow = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontFamily: Xr.font, fontSize: 9, height: 1.1, fontWeight: FontWeight.w600, letterSpacing: 1.2, color: Xr.muted);
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(gradient: Xr.chip, borderRadius: BorderRadius.circular(14), border: Border.all(color: Xr.chipBorder)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_mon[date.month - 1], style: small),
          Text('${date.day}'.padLeft(2, '0'), style: const TextStyle(fontFamily: Xr.font, fontSize: 19, height: 1.1, fontWeight: FontWeight.w600, color: Xr.accentText)),
          if (showWeekday) Text(_dow[date.weekday - 1], style: small),
        ],
      ),
    );
  }
}

/// `.infocard .ir` — icon + bold line + muted line (+ optional extra).
class XrInfoRow extends StatelessWidget {
  const XrInfoRow({super.key, required this.icon, required this.title, this.subtitle, this.extra, this.last = false, this.onTap});
  final String icon;
  final String title;
  final String? subtitle;
  final Widget? extra;
  final bool last;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final w = Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(border: last ? null : const Border(bottom: BorderSide(color: Xr.rowRule))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(padding: EdgeInsets.only(top: 1)),
          XrIcon(icon, color: Xr.accentText),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(subtitle!, style: const TextStyle(fontFamily: Xr.font, fontSize: 11, fontWeight: FontWeight.w300, color: Xr.muted)),
                ?extra,
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return w;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: w);
  }
}

/// `.panel.infocard` — a panel of [XrInfoRow]s, padding 6/18.
class XrInfoCard extends StatelessWidget {
  const XrInfoCard({super.key, required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => XrPanel(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
      );
}

/// `.progress` — 4px track with a glowing accent fill; margin 6 top / 26 bottom.
class XrProgress extends StatelessWidget {
  const XrProgress({super.key, required this.value, this.margin = const EdgeInsets.only(top: 6, bottom: 26)});
  final double value;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: margin,
      child: Container(
        height: 4,
        decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: BorderRadius.circular(2)),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: value.clamp(0, 1),
          child: Container(
            decoration: BoxDecoration(
              color: Xr.accent,
              borderRadius: BorderRadius.circular(2),
              boxShadow: const [BoxShadow(color: Xr.accent, blurRadius: 10)],
            ),
          ),
        ),
      ),
    );
  }
}

/// `.ring` / `.ringbig` — conic accent arc with a dark centre label.
class XrRing extends StatelessWidget {
  const XrRing({super.key, required this.fraction, required this.label, this.size = 54, this.inner = 44, this.centre = const Color(0xFF160609)});
  final double fraction;
  final String label;
  final double size;
  final double inner;
  final Color centre;

  @override
  Widget build(BuildContext context) {
    final f = fraction.clamp(0.0, 1.0);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(
          startAngle: 0,
          endAngle: math.pi * 2,
          transform: const GradientRotation(-math.pi / 2),
          colors: const [Xr.accent, Xr.accent, Color(0x26FFFFFF), Color(0x26FFFFFF)],
          stops: [0, f, f, 1],
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: inner,
        height: inner,
        decoration: BoxDecoration(shape: BoxShape.circle, color: centre),
        alignment: Alignment.center,
        child: Text(label, style: TextStyle(fontFamily: Xr.font, fontSize: size >= 74 ? 15 : 13, fontWeight: FontWeight.w600, color: Colors.white)),
      ),
    );
  }
}

/// `.check` — 22px circle; [on] fills it accent with a tick.
class XrCheck extends StatelessWidget {
  const XrCheck({super.key, this.on = false});
  final bool on;

  @override
  Widget build(BuildContext context) => Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? Xr.accent : null,
          border: Border.all(color: on ? Xr.accent : const Color(0x66FFFFFF), width: 1.5),
        ),
        alignment: Alignment.center,
        child: on ? const XrIcon('check', size: 13, stroke: 3, color: Colors.white) : null,
      );
}

/// `.cover` — 230px header bleeding under the status bar with a dark shade
/// and bottom-aligned content (padding 0 20 18). Supply [image] or
/// [background].
class XrCover extends StatelessWidget {
  const XrCover({super.key, this.imageUrl, this.background, this.child, this.height = 230, this.shade = true});

  final String? imageUrl;
  final Gradient? background;
  final Widget? child;
  final double height;
  final bool shade;

  /// The mockup's fallback cover — `radial-gradient(120% 90% at 80% 10%,#E41A28,#3a070b 60%,#000)`.
  static const RadialGradient fallback = RadialGradient(
    center: Alignment(.6, -.8),
    radius: 1.2,
    colors: [Color(0xFFE41A28), Color(0xFF3A070B), Colors.black],
    stops: [0, .6, 1],
  );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final url = imageUrl?.trim() ?? '';
    return SizedBox(
      height: height + top,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (url.isNotEmpty)
            CachedNetworkImage(
              imageUrl: url,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => DecoratedBox(decoration: BoxDecoration(gradient: background ?? fallback)),
            )
          else
            DecoratedBox(decoration: BoxDecoration(gradient: background ?? fallback)),
          if (shade)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x1A000000), Color(0xD9000000)],
                ),
              ),
            ),
          if (child != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
              child: Align(alignment: Alignment.bottomLeft, child: child),
            ),
        ],
      ),
    );
  }
}

/// `.kv` — muted key, medium value.
class XrKeyValue extends StatelessWidget {
  const XrKeyValue({super.key, required this.k, required this.v, this.good = false});
  final String k;
  final String v;
  final bool good;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Expanded(child: Text(k, style: const TextStyle(fontFamily: Xr.font, fontSize: 12.5, fontWeight: FontWeight.w300, color: Xr.muted))),
            Text(v, style: TextStyle(fontFamily: Xr.font, fontSize: 12.5, fontWeight: FontWeight.w500, color: good ? Xr.green : Colors.white)),
          ],
        ),
      );
}

/// `.mini` — small widget tile inside an event row.
class XrMini extends StatelessWidget {
  const XrMini({super.key, this.title, this.child, this.background});
  final String? title;
  final Widget? child;
  final Gradient? background;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          gradient: background ?? Xr.chip,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: background != null ? const Color(0x33FFFFFF) : Xr.chipBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(title!, style: const TextStyle(fontFamily: Xr.font, fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white)),
              ),
            if (child != null)
              DefaultTextStyle(
                style: const TextStyle(fontFamily: Xr.font, fontSize: 10, height: 1.35, color: Xr.body),
                child: child!,
              ),
          ],
        ),
      );
}

// =========================================================================
// Home board tiles
// =========================================================================

enum XrTileKind { post, job, skill, event, group, match }

/// The home board's widget tiles (`.w-post`, `.w-job`, `.w-skill`,
/// `.w-event`, `.w-group`, `.w-match`) — surface only; callers lay out the
/// label/title/meta inside with [Xr.wLabel] / [Xr.wTitle] / [Xr.wMeta].
class XrTile extends StatelessWidget {
  const XrTile({super.key, required this.kind, required this.child, this.onTap, this.padded = true});
  final XrTileKind kind;
  final Widget child;
  final VoidCallback? onTap;

  /// False for tiles with a full-bleed image/cover on top (`.w-post`, `.w-event`).
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rChip);
    final (Gradient? g, Color? c, Color border) = switch (kind) {
      XrTileKind.post => (Xr.chip, null, Xr.chipBorder),
      XrTileKind.job => (Xr.linear(160, const [Color(0x52E41A28), Color(0x0AE41A28)]), null, const Color(0x8CE41A28)),
      XrTileKind.skill => (Xr.linear(160, const [Color(0x47C27A4A), Color(0x08C27A4A)]), null, const Color(0x8CC27A4A)),
      XrTileKind.event => (null, const Color(0xFF120D08), const Color(0x80E6DBB4)),
      XrTileKind.group => (Xr.chip, null, const Color(0x59FFFFFF)),
      XrTileKind.match => (
          const RadialGradient(center: Alignment(1, -1), radius: 1.2, colors: [Color(0x8CE41A28), Color(0x33000000)], stops: [0, .6]),
          null,
          const Color(0x4DFFFFFF),
        ),
    };
    Widget body = padded ? Padding(padding: const EdgeInsets.all(14), child: child) : child;
    body = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: g,
        color: c,
        borderRadius: r,
        border: kind == XrTileKind.group ? null : Border.all(color: border),
      ),
      child: body,
    );
    if (kind == XrTileKind.group) {
      body = CustomPaint(foregroundPainter: _DashedRRect(color: border, radius: Xr.rChip), child: body);
    }
    if (onTap == null) return body;
    return Material(type: MaterialType.transparency, child: InkWell(borderRadius: r, onTap: onTap, child: body));
  }
}

class _DashedRRect extends CustomPainter {
  const _DashedRRect({required this.color, required this.radius});
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(.5), Radius.circular(radius)));
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, math.min(d + 3, m.length)), p);
        d += 6;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRRect old) => old.color != color;
}

/// `.w-label` row — icon + uppercase label in the tile's colour.
class XrTileLabel extends StatelessWidget {
  const XrTileLabel(this.text, {super.key, this.icon, this.color = Colors.white, this.leading});
  final String text;
  final String? icon;
  final Color color;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          children: [
            if (leading != null) ...[leading!, const SizedBox(width: 6)],
            if (icon != null) ...[XrIcon(icon!, size: 12, color: color), const SizedBox(width: 6)],
            Expanded(child: Text(text.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: Xr.wLabel.copyWith(color: color))),
          ],
        ),
      );
}

/// `.masonry` — two columns, 10px gaps; items alternate columns.
class XrMasonry extends StatelessWidget {
  const XrMasonry({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final a = <Widget>[], b = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      final col = i.isEven ? a : b;
      col.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: children[i]));
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: a)),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: b)),
      ],
    );
  }
}

/// `.feat` — 232×150 featured card in the home strip.
class XrFeatureCard extends StatelessWidget {
  const XrFeatureCard({super.key, required this.kicker, required this.title, required this.background, this.onTap, this.footer, this.imageUrl, this.kickerIcon});
  final String kicker;
  final String? kickerIcon;
  final String title;
  final Gradient background;
  final String? imageUrl;
  final Widget? footer;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(Xr.rPanel);
    final url = imageUrl?.trim() ?? '';
    return SizedBox(
      width: 232,
      height: 150,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(gradient: background, borderRadius: r, border: Border.all(color: Xr.panelBorder)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (url.isNotEmpty) ...[
                  CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, errorWidget: (_, _, _) => const SizedBox.shrink()),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x1A000000), Color(0xD9000000)]),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Row(
                        children: [
                          if (kickerIcon != null) ...[XrIcon(kickerIcon!, size: 12, color: const Color(0xBFFFFFFF)), const SizedBox(width: 4)],
                          Flexible(
                            child: Text(
                              kicker.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Xr.wLabel.copyWith(color: const Color(0xBFFFFFFF)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(title, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: Xr.font, fontSize: 16, height: 1.25, fontWeight: FontWeight.w600, color: Colors.white)),
                      if (footer != null) ...[const SizedBox(height: 10), footer!],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =========================================================================
// Forms
// =========================================================================

/// `.inp` — 48 tall, radius 15, accent border on focus.
class XrInput extends StatelessWidget {
  const XrInput({super.key, required this.controller, this.hint, this.keyboardType, this.validator, this.onChanged, this.textCapitalization = TextCapitalization.sentences, this.maxLength, this.prefix, this.readOnly = false, this.onTap, this.textInputAction, this.obscure = false});

  final TextEditingController controller;
  final String? hint;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final TextCapitalization textCapitalization;
  final int? maxLength;
  final Widget? prefix;
  final bool readOnly;
  final VoidCallback? onTap;
  final TextInputAction? textInputAction;
  final bool obscure;

  static OutlineInputBorder _b(Color c) => OutlineInputBorder(borderRadius: BorderRadius.circular(Xr.rCtl), borderSide: BorderSide(color: c));

  static InputDecoration decoration({String? hint, Widget? prefix, bool multiline = false}) => InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(fontFamily: Xr.font, fontSize: 13.5, fontWeight: FontWeight.w300, color: Xr.muted),
        filled: true,
        fillColor: const Color(0x0DFFFFFF),
        isDense: true,
        counterText: '',
        prefixIcon: prefix == null ? null : Padding(padding: const EdgeInsets.only(left: 14, right: 10), child: prefix),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        contentPadding: multiline ? const EdgeInsets.all(14) : const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
        border: _b(multiline ? Xr.chipBorder : const Color(0x2EFFFFFF)),
        enabledBorder: _b(multiline ? Xr.chipBorder : const Color(0x2EFFFFFF)),
        focusedBorder: _b(Xr.accent),
        errorBorder: _b(Xr.alert),
        focusedErrorBorder: _b(Xr.alert),
        errorStyle: const TextStyle(fontFamily: Xr.font, fontSize: 11, color: Xr.accentText),
      );

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        keyboardType: keyboardType,
        validator: validator,
        onChanged: onChanged,
        maxLength: maxLength,
        readOnly: readOnly,
        onTap: onTap,
        obscureText: obscure,
        textInputAction: textInputAction,
        textCapitalization: textCapitalization,
        cursorColor: Xr.accent,
        style: Xr.input,
        decoration: decoration(hint: hint, prefix: prefix),
      );
}

/// `.ta` — multi-line field, min 96 tall, radius 16, 14/300.
class XrTextArea extends StatelessWidget {
  const XrTextArea({super.key, required this.controller, this.hint, this.minLines = 4, this.maxLines = 10, this.validator, this.onChanged, this.maxLength, this.bare = false, this.autofocus = false});

  final TextEditingController controller;
  final String? hint;
  final int minLines;
  final int maxLines;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final int? maxLength;

  /// Borderless 16px variant (`VIEWS.compose` textarea).
  final bool bare;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        minLines: minLines,
        maxLines: maxLines,
        validator: validator,
        onChanged: onChanged,
        maxLength: maxLength,
        autofocus: autofocus,
        textCapitalization: TextCapitalization.sentences,
        cursorColor: Xr.accent,
        style: TextStyle(fontFamily: Xr.font, fontSize: bare ? 16 : 14, fontWeight: FontWeight.w300, color: Colors.white),
        decoration: bare
            ? InputDecoration(
                hintText: hint,
                hintStyle: const TextStyle(fontFamily: Xr.font, fontSize: 16, fontWeight: FontWeight.w300, color: Xr.muted),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                counterText: '',
                contentPadding: EdgeInsets.zero,
              )
            : XrInput.decoration(hint: hint, multiline: true),
      );
}

// =========================================================================
// Sheets, menus, toasts
// =========================================================================

/// Opens a `.sheet` — 30px top radius, dark-red gradient, grab handle,
/// padding 10 20 34 — over a `.overlay` scrim.
Future<T?> showXrSheet<T>(BuildContext context, {required WidgetBuilder builder, bool scrollControlled = true}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: scrollControlled,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x8C000000),
    builder: (ctx) => XrSheet(child: builder(ctx)),
  );
}

class XrSheet extends StatelessWidget {
  const XrSheet({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFA280E12), Color(0xFC0C0608)]),
          border: Border(top: BorderSide(color: Color(0x33FFFFFF))),
          boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 60, offset: Offset(0, -30))],
        ),
        padding: EdgeInsets.fromLTRB(20, 10, 20, math.max(34, mq.padding.bottom + 12)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 44,
                height: 5,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(color: const Color(0x59FFFFFF), borderRadius: BorderRadius.circular(3)),
              ),
            ),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

/// One `.menu .mi` row.
class XrMenuItem {
  const XrMenuItem({required this.icon, required this.label, required this.onTap, this.destructive = false});
  final String icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
}

/// The long-press `.menu` — optional emoji row over action rows, docked at
/// the bottom of a blurred `.overlay`.
Future<void> showXrMenu(BuildContext context, {List<String> emojis = const [], ValueChanged<String>? onEmoji, List<XrMenuItem> items = const []}) {
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x8C000000),
    pageBuilder: (ctx, _, _) {
      final bottom = math.max(30.0, MediaQuery.paddingOf(ctx).bottom + 12);
      return BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
        child: GestureDetector(
          onTap: () => Navigator.of(ctx).pop(),
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 14, 14, bottom),
            child: Align(
              alignment: Alignment.bottomCenter,
              child: GestureDetector(
                onTap: () {},
                child: Material(
                  color: const Color(0xF5160C0E),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26), side: const BorderSide(color: Color(0x29FFFFFF))),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (emojis.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                          decoration: BoxDecoration(border: items.isEmpty ? null : const Border(bottom: BorderSide(color: Xr.hair))),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              for (final e in emojis)
                                InkResponse(
                                  radius: 21,
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    onEmoji?.call(e);
                                  },
                                  child: SizedBox(width: 42, height: 42, child: Center(child: Text(e, style: const TextStyle(fontSize: 24)))),
                                ),
                            ],
                          ),
                        ),
                      for (final it in items)
                        InkWell(
                          onTap: () {
                            Navigator.of(ctx).pop();
                            it.onTap();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
                            child: Row(
                              children: [
                                XrIcon(it.icon, color: it.destructive ? Xr.accentText : Colors.white),
                                const SizedBox(width: 14),
                                Text(it.label, style: TextStyle(fontFamily: Xr.font, fontSize: 14, color: it.destructive ? Xr.accentText : Colors.white)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// `.toast` — green confirmation card that drops in under the status bar for
/// 2.4s. Use only to confirm something that actually happened.
void showXrToast(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  late OverlayEntry entry;
  entry = OverlayEntry(builder: (ctx) => _XrToast(message: message, onDone: () => entry.remove()));
  overlay.insert(entry);
}

class _XrToast extends StatefulWidget {
  const _XrToast({required this.message, required this.onDone});
  final String message;
  final VoidCallback onDone;

  @override
  State<_XrToast> createState() => _XrToastState();
}

class _XrToastState extends State<_XrToast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void initState() {
    super.initState();
    unawaited(_c.forward().whenComplete(widget.onDone));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 10;
    return Positioned(
      top: top,
      left: 20,
      right: 20,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          // @keyframes fade: 0% hidden/-8px, 10–80% shown, 100% hidden.
          final t = _c.value;
          final o = t < .1 ? t / .1 : t > .8 ? (1 - (t - .8) / .2) : 1.0;
          final dy = t < .1 ? -8 * (1 - t / .1) : 0.0;
          return Opacity(opacity: o.clamp(0, 1), child: Transform.translate(offset: Offset(0, dy), child: child));
        },
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(
              color: const Color(0xF214281C),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0x807BE3A4)),
            ),
            child: Row(
              children: [
                const XrIcon('check', size: 18, stroke: 2.4, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(child: Text(widget.message, style: const TextStyle(fontFamily: Xr.font, fontSize: 12.5, color: Colors.white))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =========================================================================
// Chat
// =========================================================================

/// `.bub` — chat bubble; [mine] is accent with a 6px bottom-right corner,
/// theirs is white .09 with a 6px bottom-left corner. [reaction] is `.rx`.
class XrBubble extends StatelessWidget {
  const XrBubble({super.key, required this.child, required this.mine, this.reaction});
  final Widget child;
  final bool mine;
  final String? reaction;

  @override
  Widget build(BuildContext context) {
    final maxW = MediaQuery.sizeOf(context).width * .76;
    final bubble = Container(
      constraints: BoxConstraints(maxWidth: maxW),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
      decoration: BoxDecoration(
        color: mine ? Xr.accent : const Color(0x17FFFFFF),
        border: mine ? null : Border.all(color: const Color(0x1FFFFFFF)),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(20),
          topRight: const Radius.circular(20),
          bottomLeft: Radius.circular(mine ? 20 : 6),
          bottomRight: Radius.circular(mine ? 6 : 20),
        ),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(fontFamily: Xr.font, fontSize: 13, height: 1.4, color: Colors.white),
        child: child,
      ),
    );
    if (reaction == null || reaction!.isEmpty) return bubble;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          bubble,
          Positioned(
            bottom: -12,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 1, horizontal: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF1D1214),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0x33FFFFFF)),
              ),
              child: Text(reaction!, style: const TextStyle(fontSize: 11)),
            ),
          ),
        ],
      ),
    );
  }
}

/// `.composer` — bottom bar at rgba(0,0,0,.9) with a top hairline,
/// padding 10 16 30.
class XrComposer extends StatelessWidget {
  const XrComposer({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottom = mq.viewInsets.bottom > 0 ? 10.0 : math.max(30.0, mq.padding.bottom + 8);
    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 16, bottom),
      decoration: const BoxDecoration(color: Color(0xE6000000), border: Border(top: BorderSide(color: Xr.rowRule))),
      child: Row(children: [for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 10), children[i]]]),
    );
  }
}

/// `.composer .field2` input — 42 tall pill.
class XrComposerField extends StatelessWidget {
  const XrComposerField({super.key, required this.controller, this.hint = 'Message…', this.onSubmitted, this.focusNode, this.enabled = true});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(color: const Color(0x12FFFFFF), borderRadius: BorderRadius.circular(21), border: Border.all(color: Xr.chipBorder)),
        alignment: Alignment.centerLeft,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          minLines: 1,
          maxLines: 5,
          onSubmitted: onSubmitted,
          textCapitalization: TextCapitalization.sentences,
          cursorColor: Xr.accent,
          style: const TextStyle(fontFamily: Xr.font, fontSize: 13, color: Colors.white),
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            contentPadding: const EdgeInsets.symmetric(vertical: 11),
            hintText: hint,
            hintStyle: const TextStyle(fontFamily: Xr.font, fontSize: 13, fontWeight: FontWeight.w300, color: Xr.muted),
          ),
        ),
      );
}

/// `.sysmsg` — centred timestamp between messages.
class XrSysMsg extends StatelessWidget {
  const XrSysMsg(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text, textAlign: TextAlign.center, style: const TextStyle(fontFamily: Xr.font, fontSize: 10.5, color: Xr.faint)),
      );
}

/// Empty / loading / error states in the redesign's voice: a centred panel
/// with body text (`VIEWS.events` past-tab panel).
class XrEmpty extends StatelessWidget {
  const XrEmpty(this.message, {super.key, this.action});
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20),
        child: XrPanel(
          child: Column(
            children: [
              Text(message, textAlign: TextAlign.center, style: Xr.bodyText),
              if (action != null) ...[const SizedBox(height: 14), action!],
            ],
          ),
        ),
      );
}

/// Centred accent spinner for loading states.
class XrLoading extends StatelessWidget {
  const XrLoading({super.key, this.padding = const EdgeInsets.symmetric(vertical: 40)});
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Xr.accent))),
      );
}
