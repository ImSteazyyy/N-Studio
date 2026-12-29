import 'dart:io';

import 'package:flutter/foundation.dart'
    show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';

import 'app/bundled_model.dart';
import 'app/shell.dart';
import 'services/platform_service.dart';
import 'screens/setup_screen.dart';
import 'app/state.dart';
import 'app/storage.dart';
import 'app/theme.dart';
import 'widgets/fps_overlay.dart';
import 'widgets/theme_reveal.dart';
import 'widgets/toasts.dart';
import 'src/rust/api/engine.dart';
import 'src/rust/frb_generated.dart';
import 'l10n/strings.dart';
import 'services/bg_removal_service.dart';
import 'services/premium_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // the online cut-out provider is gone: drop its stored key (old installs only)
  purgeLegacyBgKey();
  // fonts bundled with the app (SIL Open Font License)
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Inter',
      'Instrument Serif',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield LicenseEntryWithLineBreaks(const [
      'Doto',
    ], await rootBundle.loadString('assets/fonts/Doto-OFL.txt'));
  });
  // bundled local AI model: Apache-2.0 (U-2-Net) and MIT (rembg export)
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'U²-Net-p (AI cut-out model)',
    ], await rootBundle.loadString('assets/models/U2NET-LICENSE.txt'));
  });
  await RustLib.init();
  await AppPaths.init();
  // copies the bundled model in the background; the UI does not wait for it
  BundledModel.ensure(AppPaths.I.models);
  await AppState.I.load();
  await PremiumService.I.load();
  // grid thumbnails of thousands of icons: the default cache (1000 images /
  // 100 MB) keeps stale decodes of scrolled-away tiles on a phone
  PaintingBinding.instance.imageCache
    ..maximumSize = 300
    ..maximumSizeBytes = 64 << 20;
  // phones: 4 Rust workers by default (a mid-range phone: 2 big + 6
  // little cores; all 8 at full load mostly adds heat and battery drain)
  setWorkerThreads(n: AppState.I.threads > 0 ? AppState.I.threads : 4);
  if (Platform.isAndroid) {
    // Keep the app portrait without touching system auto-rotate settings.
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
  }
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarContrastEnforced: false,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(ThemeReveal.wrap(const IconFormatterApp()));
}

/// Language last sent to the Android side.
String? _nativeLang;

class IconFormatterApp extends StatelessWidget {
  const IconFormatterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final lang = AppState.I.appearance.languageCode;
        S.current = stringsFor(lang);
        if (Platform.isAndroid && lang != _nativeLang) {
          _nativeLang = lang;
          PlatformService.setLanguage(lang);
        }
        return MaterialApp(
          // a new language rebuilds every screen (pages are kept alive)
          key: ValueKey(lang),
          locale: Locale(lang),
          supportedLocales: [for (final c in appLanguages.keys) Locale(c)],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          title: S.iconFormatter,
          navigatorKey: Toasts.navigatorKey,
          navigatorObservers: [NoticeRouteObserver()],
          debugShowCheckedModeBanner: false,
          theme: buildTheme(AppState.I.appearance),
          // notices live at the top, above dialogs and sheets
          builder: (context, child) {
            // status and navigation bar icons follow light / dark
            final light = AppState.I.appearance.light;
            final page = AnnotatedRegion<SystemUiOverlayStyle>(
              value:
                  (light
                          ? SystemUiOverlayStyle.dark
                          : SystemUiOverlayStyle.light)
                      .copyWith(
                        statusBarColor: Colors.transparent,
                        systemNavigationBarColor: Colors.transparent,
                        systemNavigationBarContrastEnforced: false,
                      ),
              child: ToastHost(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    child ?? const SizedBox(),
                    if (AppState.I.fpsOverlayVisible) const FpsOverlay(),
                  ],
                ),
              ),
            );
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(textScaler: _Scaled(mq.textScaler, 0.93)),
              child: page,
            );
          },
          // first launch (any platform): the short tour, then the app
          home: !AppState.I.setupDone
              ? const OnboardingScreen()
              : const Shell(),
        );
      },
    );
  }
}

/// The system text size times [factor] (user accessibility settings kept).
class _Scaled extends TextScaler {
  const _Scaled(this.base, this.factor);

  final TextScaler base;
  final double factor;

  @override
  double scale(double fontSize) => base.scale(fontSize) * factor;

  @override
  double get textScaleFactor => base.scale(1) * factor;

  @override
  bool operator ==(Object other) =>
      other is _Scaled && other.base == base && other.factor == factor;

  @override
  int get hashCode => Object.hash(base, factor);
}
