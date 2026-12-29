// Design tokens: the one source of colours, spacing, radii, type and motion.
//
// Change values here only. docs/DESIGN_SYSTEM.md and docs/design_tokens.json
// are generated from this file (tool/gen_design_tokens.py) and the test
// test/design_tokens_test.dart fails when they drift apart.
//
// Widgets read colours through `context.tokens`, which depends on the theme,
// so they rebuild when light / dark changes. Code without a BuildContext
// (painters, theme building) reads Palette / NothingColors, which are thin
// accessors of the same values.

import 'package:flutter/material.dart';

/// Colour tokens, one explicit value per theme. Attached to ThemeData through
/// `extensions`, so `Theme.of(context)` notifies every dependent widget.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.page,
    required this.card,
    required this.raised,
    required this.control,
    required this.tertiary,
    required this.overlay,
    required this.menuTint,
    required this.toast,
    required this.navPill,
    required this.checkA,
    required this.checkB,
    required this.handle,
    required this.text,
    required this.text2,
    required this.text3,
    required this.fg,
    required this.onFg,
    required this.on,
    required this.onOn,
    required this.thumb,
    required this.danger,
    required this.warn,
    required this.ok,
    required this.info,
    required this.accentRed,
    required this.accentInk,
    required this.accentPaper,
    required this.scrimDialog,
    required this.scrimMenu,
    required this.scrimPhoto,
    required this.scrimStrong,
    required this.onScrim,
    required this.shadow,
    required this.maskOpaque,
  });

  /// Pure black page in dark (AMOLED).
  final Color page;

  /// Cards, sheets, dialogs, inputs and chips.
  final Color card;

  /// Raised controls, snack bars, popup menus.
  final Color raised;

  /// Darker control surface (LiquidGlass `dark: true`).
  final Color control;

  /// Active filter / done step fill when it is not the "on" pill.
  final Color tertiary;

  /// Dialogs, sheets and menus tint base.
  final Color overlay;

  /// Faint tint over [overlay] for menus.
  final Color menuTint;

  /// Notices and toasts.
  final Color toast;

  /// Blurred floating bar and notices.
  final Color navPill;

  /// Checkerboard behind transparent icons.
  final Color checkA;
  final Color checkB;

  /// Drag handle of a sheet (non-text, needs 3:1 on [card]).
  final Color handle;

  /// Text: primary, secondary, tertiary (hints).
  final Color text;
  final Color text2;
  final Color text3;

  /// Foreground icon / mark colour and the label colour on it.
  final Color fg;
  final Color onFg;

  /// The "on" pill (selection, switch track) and the text / icons on it.
  final Color on;
  final Color onOn;

  /// Slider thumb.
  final Color thumb;

  /// Status colours (text on [card] needs 4.5:1).
  final Color danger;
  final Color warn;
  final Color ok;
  final Color info;

  /// Mono & Red accent.
  final Color accentRed;

  /// Label on a coloured (accent) fill: ink on light accents, paper on dark.
  final Color accentInk;
  final Color accentPaper;

  /// Fixed overlays: a dim behind dialogs and menus, a chip over photos, a
  /// strong scrim behind the FPS counter. Same in both themes on purpose.
  final Color scrimDialog;
  final Color scrimMenu;
  final Color scrimPhoto;
  final Color scrimStrong;

  /// Text on a fixed scrim.
  final Color onScrim;

  /// Drop shadow of floating surfaces.
  final Color shadow;

  /// Opaque black used as the alpha mask of a fade (its colour is not shown).
  final Color maskOpaque;

  static const light = AppTokens(
    page: Color(0xFFF2F2F2),
    card: Color(0xFFFFFFFF),
    raised: Color(0xFFE8E8E8),
    control: Color(0xFFE2E2E2),
    tertiary: Color(0xFFC8C8C8),
    overlay: Color(0xFFF5F5F5),
    menuTint: Color(0xFFE6E6E6),
    toast: Color(0xF2FFFFFF),
    navPill: Color(0xD9FFFFFF),
    checkA: Color(0xFFDCDCDC),
    checkB: Color(0xFFF0F0F0),
    handle: Color(0xFF888888),
    text: Color(0xFF0A0A0A),
    text2: Color(0xFF525252),
    text3: Color(0xFF6B6B6B),
    fg: Color(0xFF0A0A0A),
    onFg: Color(0xFFFFFFFF),
    on: Color(0xFF0A0A0A),
    onOn: Color(0xFFFFFFFF),
    thumb: Color(0xFFFFFFFF),
    danger: Color(0xFFB23A2B),
    warn: Color(0xFF8C6A10),
    ok: Color(0xFF3E7A2B),
    info: Color(0xFF2B63C4),
    accentRed: Color(0xFFD71921),
    accentInk: Color(0xFF17150F),
    accentPaper: Color(0xFFFFFFFF),
    scrimDialog: Color(0x59000000),
    scrimMenu: Color(0x38000000),
    scrimPhoto: Color(0x8C000000),
    scrimStrong: Color(0xCC000000),
    onScrim: Color(0xFFFFFFFF),
    shadow: Color(0x66000000),
    maskOpaque: Color(0xFF000000),
  );

  static const dark = AppTokens(
    page: Color(0xFF000000),
    card: Color(0xFF121212),
    raised: Color(0xFF1A1A1A),
    control: Color(0xFF242424),
    tertiary: Color(0xFF323232),
    overlay: Color(0xFF181818),
    menuTint: Color(0xFF262626),
    toast: Color(0xF21E1E1E),
    navPill: Color(0xD9161616),
    checkA: Color(0xFF222222),
    checkB: Color(0xFF1A1A1A),
    handle: Color(0xFF666666),
    text: Color(0xFFF2F2F2),
    text2: Color(0xFFB0B0B0),
    text3: Color(0xFF7D7D7D),
    fg: Color(0xFFFFFFFF),
    onFg: Color(0xFF0A0A0A),
    on: Color(0xFFF2F2F2),
    onOn: Color(0xFF0A0A0A),
    thumb: Color(0xFFFFFFFF),
    danger: Color(0xFFD07A6A),
    warn: Color(0xFFD6B25E),
    ok: Color(0xFF8FB07A),
    info: Color(0xFF6FA8FF),
    accentRed: Color(0xFFD71921),
    accentInk: Color(0xFF17150F),
    accentPaper: Color(0xFFFFFFFF),
    scrimDialog: Color(0x59000000),
    scrimMenu: Color(0x38000000),
    scrimPhoto: Color(0x8C000000),
    scrimStrong: Color(0xCC000000),
    onScrim: Color(0xFFFFFFFF),
    shadow: Color(0x66000000),
    maskOpaque: Color(0xFF000000),
  );

  /// The set for a brightness.
  static AppTokens of(Brightness b) => b == Brightness.light ? light : dark;

  @override
  AppTokens copyWith() => this;

  @override
  AppTokens lerp(ThemeExtension<AppTokens>? other, double t) {
    if (other is! AppTokens) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return AppTokens(
      page: l(page, other.page),
      card: l(card, other.card),
      raised: l(raised, other.raised),
      control: l(control, other.control),
      tertiary: l(tertiary, other.tertiary),
      overlay: l(overlay, other.overlay),
      menuTint: l(menuTint, other.menuTint),
      toast: l(toast, other.toast),
      navPill: l(navPill, other.navPill),
      checkA: l(checkA, other.checkA),
      checkB: l(checkB, other.checkB),
      handle: l(handle, other.handle),
      text: l(text, other.text),
      text2: l(text2, other.text2),
      text3: l(text3, other.text3),
      fg: l(fg, other.fg),
      onFg: l(onFg, other.onFg),
      on: l(on, other.on),
      onOn: l(onOn, other.onOn),
      thumb: l(thumb, other.thumb),
      danger: l(danger, other.danger),
      warn: l(warn, other.warn),
      ok: l(ok, other.ok),
      info: l(info, other.info),
      accentRed: l(accentRed, other.accentRed),
      accentInk: l(accentInk, other.accentInk),
      accentPaper: l(accentPaper, other.accentPaper),
      scrimDialog: l(scrimDialog, other.scrimDialog),
      scrimMenu: l(scrimMenu, other.scrimMenu),
      scrimPhoto: l(scrimPhoto, other.scrimPhoto),
      scrimStrong: l(scrimStrong, other.scrimStrong),
      onScrim: l(onScrim, other.onScrim),
      shadow: l(shadow, other.shadow),
      maskOpaque: l(maskOpaque, other.maskOpaque),
    );
  }
}

/// `context.tokens`: the colour set of the current theme. Depends on the
/// theme, so the widget rebuilds when light / dark changes.
extension AppTokensOf on BuildContext {
  AppTokens get tokens {
    final theme = Theme.of(this);
    return theme.extension<AppTokens>() ?? AppTokens.of(theme.brightness);
  }
}

/// Shared text styles for headings and overlays. Pages use these instead of
/// their own TextStyle or textTheme slots, so titles match on every screen.
abstract final class UiText {
  /// Screen heading: pre-Monolith title style.
  static TextStyle screenTitle(BuildContext context) => TextStyle(
    fontSize: AppType.title,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: context.tokens.text,
  );

  /// Section heading: label size in the secondary text colour.
  static TextStyle sectionTitle(BuildContext context) => TextStyle(
    fontSize: AppType.label,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.4,
    color: context.tokens.text3,
  );

  /// Title of a bottom sheet.
  static TextStyle sheetTitle(BuildContext context) => TextStyle(
    fontSize: AppType.title,
    fontWeight: FontWeight.w700,
    color: context.tokens.text,
  );

  /// List row title.
  static TextStyle rowTitle(BuildContext context) => TextStyle(
    fontSize: AppType.bodyLarge,
    fontWeight: FontWeight.w600,
    color: context.tokens.text,
  );

  /// List row subtitle.
  static TextStyle rowSubtitle(BuildContext context) => TextStyle(
    fontSize: AppType.body,
    color: context.tokens.text2,
  );

  /// Caption text.
  static TextStyle caption(BuildContext context) => TextStyle(
    fontSize: AppType.label,
    color: context.tokens.text2,
  );

  /// Title of a dialog (theme.dart uses the same values).
  static TextStyle dialogTitle(BuildContext context) =>
      dialogTitleIn(context.tokens.text);

  /// Body text of a dialog (theme.dart uses the same values).
  static TextStyle dialogBody(BuildContext context) =>
      dialogBodyIn(context.tokens.text2);

  /// Dialog title in [color]; the theme passes its own colour.
  static TextStyle dialogTitleIn(Color color) => TextStyle(
    fontSize: AppType.title,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.4,
    color: color,
  );

  /// Dialog body in [color]; the theme passes its own colour.
  static TextStyle dialogBodyIn(Color color) =>
      TextStyle(fontSize: AppType.bodyLarge, height: 1.45, color: color);

  /// Secondary line under a row or a title (label size).
  static TextStyle note(BuildContext context) =>
      TextStyle(fontSize: AppType.label, color: context.tokens.text2);

  /// Font family of the dot-matrix titles (SIL OFL, assets/fonts/Doto-Variable.ttf).
  static const String dotFamily = 'Doto';

  /// Numeric KPI/counter style using Doto dot-matrix (fallback to Inter).
  static TextStyle dotNumber({
    required double fontSize,
    required Color color,
    FontWeight fontWeight = FontWeight.w600,
  }) => TextStyle(
    fontFamily: dotFamily,
    fontFamilyFallback: const ['Inter'],
    fontVariations: [FontVariation('wght', fontWeight.value.toDouble())],
    fontSize: fontSize,
    letterSpacing: 0.2,
    height: 1.05,
    color: color,
  );

  /// Large page title (LargeHeader). With the dot-matrix option on, Doto for Latin text;
  /// other scripts fall back to Inter. Otherwise clean Inter sans-serif.
  static TextStyle largeTitle({
    required bool nothing,
    required bool dotMatrix,
    required Color color,
  }) {
    if (dotMatrix) {
      return TextStyle(
        fontFamily: dotFamily,
        fontFamilyFallback: const ['Inter'],
        fontVariations: const [FontVariation('wght', 400)],
        fontSize: AppType.display,
        letterSpacing: 0,
        height: 1.05,
        color: color,
      );
    }
    return nothing
        ? TextStyle(
            fontFamily: 'Inter',
            fontSize: AppType.pageTitle,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: color,
            height: 1.1,
          )
        : TextStyle(
            fontFamily: 'Inter',
            fontSize: AppType.pageTitle,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.9,
            color: color,
            height: 1.1,
          );
  }

  /// Text of a toast or snack bar.
  static TextStyle toast(BuildContext context) => TextStyle(
    fontSize: AppType.body,
    fontWeight: FontWeight.w500,
    color: context.tokens.text,
  );
}

/// Spacing scale (logical pixels).
abstract final class AppSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double page = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Horizontal screen gutter: single unified 16 dp margin for every screen.
double pageGutter(BuildContext context) => AppSpace.lg;

/// Corner radius scale (logical pixels).
abstract final class AppRadius {
  static const double xs = 6;
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 20;

  /// Cards (tiles, settings groups, step cards, pack rows).
  static const double card = 24;
  static const double xl = 28;
}

/// Type scale (font sizes, logical pixels). Weights and letter spacing stay
/// with the text theme in theme.dart.
abstract final class AppType {
  static const double caption = 11;
  static const double label = 12;
  static const double body = 14;
  static const double bodyLarge = 15;
  static const double title = 22;
  static const double pageTitle = 30;
  static const double display = 32;
}

/// Motion durations. Curves stay at the call sites.
abstract final class AppMotion {
  static const Duration fast = Duration(milliseconds: 150);
  static const Duration medium = Duration(milliseconds: 250);
  static const Duration slow = Duration(milliseconds: 400);
}

/// Glyph glow (optional, Settings > Appearance): the accent at low opacity
/// behind an icon. Off when power saving stops animations.
abstract final class AppGlow {
  static const double alpha = 0.28;
  static const double blur = 22;
  static const double spread = 2;
}

/// Quick palette of the Wallpaper Generator: the Nothing blacks, red, whites and
/// greys. Fixed colours (not theme-dependent), so a wallpaper looks the same in both themes.
const kNothingBlack = Color(0xFF000000);
const kNothingRed = Color(0xFFD71921);
const kNothingCharcoal = Color(0xFF121214);
const kNothingWhite = Color(0xFFFFFFFF);
const kNothingGreyDark = Color(0xFF3A3A3C);
const kNothingGreyLight = Color(0xFF8E8E93);
const kNothingWallpaperPalette = <Color>[
  kNothingBlack,
  kNothingRed,
  kNothingCharcoal,
  kNothingWhite,
  kNothingGreyDark,
  kNothingGreyLight,
];
