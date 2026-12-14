import 'package:flutter/material.dart';

import 'cosmic.dart';

/// The Expansion app's "board" look, ported from the Claude Design canvas
/// "Expansion home — Pinterest-style widget board", page **Current app
/// style** (AppSignIn, AppMain, AppEvents … .dc.html).
///
/// It sits on the same cosmic tokens ([Cosmic]); what it adds is the flatter
/// board vocabulary those artboards share: underline fields, underline tabs,
/// a flat black tab bar, 52/40px pills, and the gold / pink / teal widget
/// accents. Numbers below are the design's CSS values, converted to Flutter
/// (letter-spacing em → px at the given font size).
abstract final class Ex {
  // ---- Colours ---------------------------------------------------------
  static const Color red = Cosmic.accentExpansion; // #E41A28
  static const Color gold = Color(0xFFE6DBB4);
  static const Color pink = Color(0xFFFF8B95);
  static const Color teal = Color(0xFF5BA8A0);
  static const Color tealLight = Color(0xFF9FD6CF);
  static const Color live = Color(0xFFFF3B47);

  /// `rgba(255,255,255,.62)` — secondary copy.
  static const Color muted = Color(0x9EFFFFFF);

  /// `rgba(255,255,255,.45)` — inactive tab-bar items.
  static const Color faint = Color(0x73FFFFFF);

  /// `#7a7a7a` — inactive underline tab.
  static const Color tabInactive = Color(0xFF7A7A7A);

  /// `rgba(255,255,255,.26)` — field underline, card hairline.
  static const Color hairline = Color(0x42FFFFFF);

  /// `rgba(255,255,255,.2)` — tab-row and tab-bar rules.
  static const Color rule = Color(0x33FFFFFF);

  /// `rgba(255,255,255,.06)` — empty picture slot.
  static const Color slot = Color(0x0FFFFFFF);

  static const double gutter = 20;
  static const double radius = 22;
  static const BorderRadius cardRadius = BorderRadius.all(Radius.circular(22));

  // ---- Type ------------------------------------------------------------
  static const String _f = Cosmic.fontFamily;

  /// MORTARVERSE / EXPANSION wordmark — 20/700, .1em.
  static const TextStyle wordmark = Cosmic.wordmark;

  /// Screen h1 on auth screens — 36/600, 1.15, .01em.
  static const TextStyle authTitle = TextStyle(
    fontFamily: _f,
    fontSize: 36,
    height: 1.15,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.36,
    color: Colors.white,
  );

  /// Tab screen h1 (Events, Groups…) — 28/600.
  static const TextStyle screenTitle = TextStyle(
    fontFamily: _f,
    fontSize: 28,
    height: 1.15,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.28,
    color: Colors.white,
  );

  /// Lede under a title — 13/1.5, muted.
  static const TextStyle lede = TextStyle(
    fontFamily: _f,
    fontSize: 13,
    height: 1.5,
    color: muted,
  );

  /// Italic tracked eyebrow — 10/500 italic, .22em, uppercase by caller.
  static const TextStyle eyebrow = TextStyle(
    fontFamily: _f,
    fontSize: 10,
    height: 1.2,
    fontWeight: FontWeight.w500,
    fontStyle: FontStyle.italic,
    letterSpacing: 2.2,
    color: gold,
  );

  /// Card title under a tile — 14/700, 1.25.
  static const TextStyle cardTitle = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    height: 1.25,
    fontWeight: FontWeight.w700,
    color: Colors.white,
  );

  /// Card meta line — 12, muted.
  static const TextStyle meta = TextStyle(
    fontFamily: _f,
    fontSize: 12,
    height: 1.4,
    color: muted,
  );

  /// Pill label — 12/500, .08em, uppercase by caller.
  static const TextStyle pill = TextStyle(
    fontFamily: _f,
    fontSize: 12,
    height: 1,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.96,
  );

  /// Underline tab — 14/700.
  static const TextStyle tab = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    fontWeight: FontWeight.w700,
  );
}

/// A tracked italic eyebrow. Upper-cases its text, as the design does.
class ExEyebrow extends StatelessWidget {
  const ExEyebrow(this.text, {super.key, this.color = Ex.gold});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: Ex.eyebrow.copyWith(color: color));
}

enum ExPillKind { red, gold, outline, teal }

/// The design's pill: 52px for primary screen actions, 40px inside cards.
class ExPill extends StatelessWidget {
  const ExPill({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = ExPillKind.red,
    this.height = 52,
    this.busy = false,
    this.expand = true,
    this.uppercase = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final ExPillKind kind;
  final double height;
  final bool busy;
  final bool expand;
  final bool uppercase;

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, Color border) = switch (kind) {
      ExPillKind.red => (Ex.red, Colors.white, Ex.red),
      ExPillKind.gold => (Ex.gold, Colors.black, Ex.gold),
      ExPillKind.outline => (Colors.transparent, Colors.white, Colors.white),
      ExPillKind.teal => (Colors.transparent, Ex.tealLight, Ex.teal),
    };
    final child = busy
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : Text(
            uppercase ? label.toUpperCase() : label,
            style: Ex.pill.copyWith(color: fg),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    // Explicitly a button for screen readers — and for the Playwright suite,
    // which finds actions with getByRole('button', {name}).
    final button = Semantics(
      button: true,
      enabled: onPressed != null && !busy,
      label: busy ? label : null,
      child: SizedBox(
      height: height,
      child: Material(
        color: onPressed == null && kind != ExPillKind.outline
            ? bg.withValues(alpha: 0.45)
            : bg,
        shape: StadiumBorder(side: BorderSide(color: border)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : onPressed,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Center(child: child),
          ),
        ),
      ),
      ),
    );
    return expand ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// Label-over-underline field (AppSignIn): italic tracked 10px label, 16/500
/// input text, 1.5px `rgba(255,255,255,.26)` underline.
class ExUnderlineField extends StatelessWidget {
  const ExUnderlineField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.obscure = false,
    this.keyboardType,
    this.validator,
    this.autocorrect = true,
    this.textInputAction,
    this.onSubmitted,
    this.suffix,
    this.textCapitalization = TextCapitalization.none,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final bool obscure;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;
  final bool autocorrect;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  /// Trailing widget inside the field, e.g. a show/hide password toggle.
  final Widget? suffix;
  final TextCapitalization textCapitalization;

  static const _line = UnderlineInputBorder(
    borderSide: BorderSide(color: Ex.hairline, width: 1.5),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label.toUpperCase(), style: Ex.eyebrow.copyWith(color: Ex.muted)),
        const SizedBox(height: 6),
        TextFormField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboardType,
          autocorrect: autocorrect,
          validator: validator,
          textInputAction: textInputAction,
          onFieldSubmitted: onSubmitted,
          textCapitalization: textCapitalization,
          cursorColor: Ex.gold,
          style: const TextStyle(
            fontFamily: Cosmic.fontFamily,
            fontSize: 16,
            fontWeight: FontWeight.w500,
            color: Colors.white,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: Color(0x59FFFFFF),
            ),
            filled: false,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 12),
            suffixIcon: suffix,
            suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            border: _line,
            enabledBorder: _line,
            focusedBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.white, width: 1.5),
            ),
            errorBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: Ex.live, width: 1.5),
            ),
            focusedErrorBorder: const UnderlineInputBorder(
              borderSide: BorderSide(color: Ex.live, width: 1.5),
            ),
          ),
        ),
      ],
    );
  }
}

/// Row of underline tabs over a full-width rule (AppMain filter row, AppEvents
/// Upcoming / Going / Past). Scrolls sideways when it doesn't fit.
class ExUnderlineTabs extends StatelessWidget {
  const ExUnderlineTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onSelect,
    this.padding = const EdgeInsets.fromLTRB(20, 12, 20, 0),
  });

  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Ex.rule)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++) ...[
              if (i > 0) const SizedBox(width: 22),
              InkWell(
                onTap: () => onSelect(i),
                child: Container(
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: i == index ? Colors.white : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    labels[i],
                    style: Ex.tab.copyWith(
                      color: i == index ? Colors.white : Ex.tabInactive,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The "‹ MORTARVERSE" exit link at the top-left of the board.
class ExMortarverseBackLink extends StatelessWidget {
  const ExMortarverseBackLink({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Back to the MORTARVERSE',
      child: InkWell(
        onTap: onTap,
        child: const SizedBox(
          height: 44,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.chevron_left_rounded, size: 20, color: Colors.white),
              SizedBox(width: 2),
              Text(
                'MORTARVERSE',
                style: TextStyle(
                  fontFamily: Cosmic.fontFamily,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.66,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A plain 44×44 back chevron (AppEnterCode, detail screens).
class ExBackButton extends StatelessWidget {
  const ExBackButton({super.key, required this.onTap, this.tooltip = 'Back'});

  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: tooltip,
        onPressed: onTap,
        icon: const Icon(Icons.chevron_left_rounded, size: 26, color: Colors.white),
      ),
    );
  }
}

/// The torn texture strip used along the bottom of the auth screens and
/// under board cards (`.tx-y` yellow, `.tx-b` blue).
class ExTexture extends StatelessWidget {
  const ExTexture.yellow({super.key, required this.height})
      : asset = 'assets/textures/texture_yellow.png';
  const ExTexture.blue({super.key, required this.height})
      : asset = 'assets/textures/texture_blue.png';

  final String asset;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: Image.asset(asset, fit: BoxFit.cover),
      );
}

/// Bordered gradient card — the board's glass tile without blur:
/// `linear-gradient(155deg, .075 → .012)` + 1px `.26` hairline, 22px radius.
class ExGlassCard extends StatelessWidget {
  const ExGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.topAccent,
  });

  final Widget child;
  final EdgeInsets padding;

  /// Optional 3px top rule (AppMain "Now hiring" tile).
  final Color? topAccent;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: Ex.cardRadius,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: Cosmic.panelFill,
          borderRadius: Ex.cardRadius,
          border: Border.all(color: Ex.hairline),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (topAccent != null) Container(height: 3, color: topAccent),
            Padding(padding: padding, child: child),
          ],
        ),
      ),
    );
  }
}

/// One destination of [ExTabBar].
class ExTabItem {
  const ExTabItem({required this.label, required this.icon, required this.activeIcon});

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// The flat tab bar from AppMain: 80px, `rgba(0,0,0,.92)`, 1px top rule,
/// white active item, `.45` inactive, 10px labels.
class ExTabBar extends StatelessWidget {
  const ExTabBar({
    super.key,
    required this.items,
    required this.index,
    required this.onSelect,
    this.itemKeys,
  });

  final List<ExTabItem> items;
  final int index;
  final ValueChanged<int> onSelect;
  final List<Key?>? itemKeys;

  /// Extra scroll padding a tab screen needs for this bar. The shell docks
  /// the bar as a normal `bottomNavigationBar` (no `extendBody`), so content
  /// never runs underneath it and nothing extra is needed.
  static double clearance(BuildContext context) => 0;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xEB000000),
        border: Border(top: BorderSide(color: Ex.rule)),
      ),
      padding: EdgeInsets.only(bottom: bottom > 0 ? bottom : 16),
      height: 64 + (bottom > 0 ? bottom : 16),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: InkWell(
                key: itemKeys != null && i < itemKeys!.length ? itemKeys![i] : null,
                onTap: () => onSelect(i),
                child: Semantics(
                  selected: i == index,
                  button: true,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        i == index ? items[i].activeIcon : items[i].icon,
                        size: 22,
                        color: i == index ? Colors.white : Ex.faint,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        items[i].label,
                        style: TextStyle(
                          fontFamily: Cosmic.fontFamily,
                          fontSize: 10,
                          fontWeight: i == index ? FontWeight.w700 : FontWeight.w600,
                          color: i == index ? Colors.white : Ex.faint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The frame shared by the sign-in / sign-up / invite-code / landing screens
/// (AppSignIn, AppEnterCode): black, red planet top-right, 20px gutters, the
/// yellow texture strip pinned 90px tall along the bottom, and an optional
/// 44px back chevron above the content.
class ExAuthScaffold extends StatelessWidget {
  const ExAuthScaffold({
    super.key,
    required this.child,
    this.onBack,
    this.texture = true,
    this.topGap = 12,
  });

  final Widget child;
  final VoidCallback? onBack;
  final bool texture;

  /// Space between the back row and the content. With no back button the
  /// row still holds its 44px, so the content sits near the design's 80px top.
  final double topGap;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const ExRedPlanet(),
          if (texture)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ExTexture.yellow(height: 90),
            ),
          SafeArea(
            bottom: false,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(20, 0, 20, texture ? 120 : 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 44,
                    child: onBack == null
                        ? null
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: Transform.translate(
                              offset: const Offset(-10, 0),
                              child: ExBackButton(onTap: onBack!),
                            ),
                          ),
                  ),
                  SizedBox(height: topGap),
                  child,
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small muted underlined link ("Forgot password?" in AppSignIn).
class ExTextLink extends StatelessWidget {
  const ExTextLink({
    super.key,
    required this.label,
    required this.onTap,
    this.color = Ex.muted,
    this.bold = false,
    this.center = true,
  });

  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool bold;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final link = InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          alignment: center ? Alignment.center : Alignment.centerLeft,
          widthFactor: 1,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: Cosmic.fontFamily,
              fontSize: 12,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
              color: color,
              decoration: TextDecoration.underline,
              decorationColor: color,
            ),
          ),
        ),
      ),
    );
    return center ? Center(child: link) : Align(alignment: Alignment.centerLeft, child: link);
  }
}

/// The "red planet" glow in the top-right of every board artboard: a 340px
/// radial (#7a1a14 → #3a0806 → black) at right:-130 top:-150, 0.8 opacity.
/// Place as the first child of a [Stack] that fills the screen.
class ExRedPlanet extends StatelessWidget {
  const ExRedPlanet({super.key});

  @override
  Widget build(BuildContext context) {
    return const Positioned(
      right: -130,
      top: -150,
      child: IgnorePointer(
        child: Opacity(
          opacity: 0.8,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                center: Alignment(-0.3, -0.3),
                colors: [Color(0xFF7A1A14), Color(0xFF3A0806), Color(0xFF000000)],
                stops: [0, 0.45, 0.75],
              ),
              boxShadow: [
                BoxShadow(color: Color(0x59E41A28), blurRadius: 120),
              ],
            ),
            child: SizedBox(width: 340, height: 340),
          ),
        ),
      ),
    );
  }
}
