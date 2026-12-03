import 'package:flutter/material.dart';

import '../widgets/common.dart' show kButtonHeight;

import 'design_tokens.dart';
import 'models.dart';
import 'state.dart';

/// Thin accessors of [AppTokens] for code without a BuildContext (painters,
/// one-off helpers). Widgets read `context.tokens` instead, so they rebuild
/// with the theme.
class Palette {
  static AppTokens get _t =>
      AppState.I.appearance.light ? AppTokens.light : AppTokens.dark;

  static Color get bg => _t.page;
  static Color get surface => _t.card;
  static Color get text => _t.text;
  static Color get text2 => _t.text2;
  static Color get text3 => _t.text3;

  /// Foreground: white on dark, near black on light (icons, overlays, primary button).
  static Color get fg => _t.fg;

  /// The opposite of [fg]: label of the primary (fg-filled) button.
  static Color get onFg => _t.onFg;

  /// Cells and solid cards of the Glass style.
  static Color get card => _t.card;

  /// Raised controls (tool buttons, chips, snack bars).
  static Color get raised => _t.raised;

  /// Dialogs, sheets and menus.
  static Color get overlayBase => _t.overlay;

  /// Notices and toasts.
  static Color get toast => _t.toast;

  /// Checkerboard behind transparent icons.
  static Color get checkA => _t.checkA;
  static Color get checkB => _t.checkB;

  // Semantic set (use only these for meaning): [selection] marks what is picked
  // or the normal state; [ok], [warn] and [danger] are status only.
  static Color get danger => _t.danger;
  static Color get ok => _t.ok;
  static Color get warn => _t.warn;
  static Color get info => _t.info;

  /// Ticks and borders of a selection. Monochrome in the Nothing style, where
  /// the accent is red and would read as an error.
  static Color get selection => _t.on;
}

/// Accent for small text on the dark surfaces. The raw Nothing red is about
/// 3.6:1 on the card colour (WCAG wants 4.5:1 below 18 px); 25% toward white
/// reaches about 4.9:1. Large text and light themes keep the accent itself.
Color accentForText(Color accent, {required bool dark}) =>
    dark ? Color.lerp(accent, AppTokens.dark.accentPaper, 0.25)! : accent;

/// One-pixel field outline used by every text field (see inputDecorationTheme).
OutlineInputBorder _fieldBorder(double radius, Color color) => _FieldOutline(
  borderRadius: BorderRadius.circular(radius),
  borderSide: BorderSide(color: color),
);

/// An outline that the field does not treat as an outline: a floating label
/// stays inside the filled box instead of sitting on its top edge, and the
/// stroke (none at rest, a line when focused) draws exactly as before.
class _FieldOutline extends OutlineInputBorder {
  const _FieldOutline({super.borderRadius, super.borderSide});

  @override
  bool get isOutline => false;
}

ThemeData buildTheme(Appearance a) {
  final t = a.light ? AppTokens.light : AppTokens.dark;
  // menus and dropdowns: a faint tint over the overlay colour, see-through
  // (the values of the Nothing style, as they were with the default settings)
  final overlay = Color.alphaBlend(
    t.menuTint.withValues(alpha: 0.072),
    t.overlay,
  ).withValues(alpha: 0.8668);
  final accent = a.accentColor;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: a.light ? Brightness.light : Brightness.dark,
      ).copyWith(
        primary: accent,
        onPrimary: accent.computeLuminance() > 0.35
            ? t.accentInk
            : t.accentPaper,
        secondary: accent,
        surface: t.card,
        onSurface: t.text,
        error: t.danger,
      );
  final density = a.compact ? VisualDensity.compact : VisualDensity.standard;
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    visualDensity: density,
    // the colour set rides on the theme: a theme change rebuilds context.tokens users
    extensions: [t],
    scaffoldBackgroundColor: t.page,
    canvasColor: t.page,
    fontFamily: 'Inter',
    textTheme:
        (a.light
                ? Typography.material2021(platform: TargetPlatform.android)
                      .black
                : Typography.material2021(platform: TargetPlatform.android)
                      .white)
            .merge(
              TextTheme(
                // page titles (Studio, AI, Pack, App, ...): large, like Settings
                headlineSmall: TextStyle(
                  fontSize: AppType.display,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.8,
                  color: t.text,
                ),
                titleLarge: TextStyle(
                  fontSize: AppType.pageTitle,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.7,
                  color: t.text,
                ),
                titleMedium: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: t.text,
                ),
                titleSmall: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: t.text2,
                  letterSpacing: 0.2,
                ),
                bodyMedium: TextStyle(color: t.text, height: 1.35),
                bodySmall: TextStyle(color: t.text2, height: 1.35),
                labelLarge: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
    iconTheme: IconThemeData(color: t.text),
    primaryTextTheme: a.light
        ? Typography.material2021(platform: TargetPlatform.android).black
        : Typography.material2021(platform: TargetPlatform.android).white,
    dividerColor: t.fg.withValues(alpha: 0.07),
    sliderTheme: SliderThemeData(
      trackHeight: 6,
      activeTrackColor: t.on,
      inactiveTrackColor: t.fg.withValues(alpha: 0.12),
      thumbColor: t.thumb,
      overlayColor: accent.withValues(alpha: 0.14),
      thumbShape: const RoundSliderThumbShape(
        enabledThumbRadius: 10,
        elevation: 2,
      ),
      trackShape: const RoundedRectSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.never,
    ),
    // One button style for the whole app: pill, kButtonHeight high, the same
    // horizontal padding and label size. Screens do not override these.
    filledButtonTheme: FilledButtonThemeData(
      // disabled ("Select apps", busy steps): white label on a dim
      // pill, readable instead of grey on grey
      // primary: the `on` pill (white in dark, near black in light), 52 dp
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        backgroundColor: t.on,
        foregroundColor: t.onOn,
        textStyle: const TextStyle(
          fontSize: AppType.bodyLarge,
          fontWeight: FontWeight.w600,
          shadows: [],
        ),
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
        // disabled: the tonal `control` fill with the grey `text3` label
        // (never black text on a dark fill; see NPrimaryButton)
        disabledForegroundColor: t.text3,
        disabledBackgroundColor: t.control,
      ).copyWith(
        iconColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? t.text3 : t.onOn,
        ),
      ),
    ),
    // secondary: `control` fill, 1 dp `tertiary` outline, 48 dp
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: t.control,
        foregroundColor: t.text,
        side: BorderSide(color: t.tertiary),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontSize: AppType.body,
          fontWeight: FontWeight.w500,
        ),
        minimumSize: const Size(64, kButtonHeight),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: accentForText(accent, dark: !a.light),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontSize: AppType.body,
          fontWeight: FontWeight.w600,
        ),
        minimumSize: const Size(48, kButtonHeight),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(shape: const CircleBorder()),
    ),
    // The one text field look: every TextField and TextFormField takes it from here.
    // Screens set only labels, hints and icons. Pinned by test/input_decoration_test.dart.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.control,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: AppSpace.md,
      ),
      hintStyle: TextStyle(color: t.text3),
      labelStyle: TextStyle(color: t.text2),
      floatingLabelStyle: TextStyle(color: t.text2),
      // no stroke at rest (the fill alone marks a field); the focused one has a line
      // rounded like every other control: a square filled rectangle looked unfinished
      border: _FieldOutline(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide.none,
      ),
      enabledBorder: _FieldOutline(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide.none,
      ),
      focusedBorder: _fieldBorder(AppRadius.md, t.text2),
    ),
    // a selected segment is a selection: the shared selection colour, not the accent
    switchTheme: SwitchThemeData(
      // Nothing style: white track and black knob when on
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.onOn : t.text2,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? t.on : t.tertiary,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: t.raised,
      contentTextStyle: TextStyle(color: t.text),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: t.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: t.fg.withValues(alpha: 0.10)),
      ),
      titleTextStyle: UiText.dialogTitleIn(t.text),
      contentTextStyle: UiText.dialogBodyIn(t.text2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      // solid: a sheet has no backdrop blur, a see-through one showed the bars behind
      backgroundColor: t.card,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: t.handle,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: t.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      textStyle: TextStyle(color: t.text, fontSize: AppType.body),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(overlay),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(overlay),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.xl),
          ),
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: EdgeInsets.zero,
      titleTextStyle: TextStyle(fontSize: AppType.bodyLarge, color: t.text),
      subtitleTextStyle: TextStyle(fontSize: AppType.label, color: t.text2),
      iconColor: t.text2,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontSize: AppType.title,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: t.text,
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: t.fg.withValues(alpha: 0.07)),
      backgroundColor: t.card,
      selectedColor: t.tertiary,
      labelStyle: TextStyle(
        color: t.text,
        fontSize: AppType.body,
        fontWeight: FontWeight.w600,
      ),
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final p in TargetPlatform.values)
          // the transition paints a backdrop behind the page: the app's own
          // background, not the scheme's lighter surface (it flashed grey)
          p: a.animations
              ? FadeForwardsPageTransitionsBuilder(backgroundColor: t.page)
              : const _NoTransition(),
      },
    ),
  );
}

class _NoTransition extends PageTransitionsBuilder {
  const _NoTransition();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
