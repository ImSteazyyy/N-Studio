import 'dart:io';

import 'package:flutter/services.dart';

import '../app/state.dart';
import '../l10n/strings.dart';

/// App installed on the device (Android only).
class InstalledApp {
  InstalledApp({
    required this.label,
    required this.package,
    required this.activity,
    required this.isSystem,
    required this.isAdaptive,
    required this.hasMonochrome,
    this.glyph = false,
  });

  final String label;
  final String package;
  final String activity;
  final bool isSystem;
  final bool isAdaptive;
  final bool hasMonochrome;

  /// The icon is the adaptive foreground alone (already cut out).
  final bool glyph;

  String get key => '$package/$activity';

  static InstalledApp fromMap(Map m) => InstalledApp(
    label: m['label'] as String? ?? '',
    package: m['package'] as String,
    activity: m['activity'] as String? ?? '',
    isSystem: m['isSystem'] as bool? ?? false,
    isAdaptive: m['isAdaptive'] as bool? ?? false,
    hasMonochrome: m['hasMonochrome'] as bool? ?? false,
    glyph: m['glyph'] == true,
  );
}

/// Native Android integration (Kotlin, see MainActivity.kt).
class PlatformService {
  static const _ch = MethodChannel('icon_formatter/native');
  static Map<String, Object?>? _flavorCache;

  /// Returns `isGithubBuild`, `isProUnlockedByDefault`, `flavor` from Android BuildConfig.
  static Future<Map<String, Object?>> buildFlavor() async {
    if (_flavorCache != null) return _flavorCache!;
    if (!Platform.isAndroid) {
      return _flavorCache = {
        'isGithubBuild': true,
        'isProUnlockedByDefault': true,
        'isBetaBuild': const bool.fromEnvironment('BETA_BUILD'),
        'flavor': 'github',
      };
    }
    try {
      final res = await _ch.invokeMapMethod<String, Object?>('buildFlavor');
      if (res != null) return _flavorCache = res;
    } catch (_) {}
    return _flavorCache = {
      'isGithubBuild': true,
      'isProUnlockedByDefault': true,
      'isBetaBuild': const bool.fromEnvironment('BETA_BUILD'),
      'flavor': 'github',
    };
  }

  static bool get isAndroid => Platform.isAndroid;

  /// Launcher apps visible to this app (queries <intent MAIN/LAUNCHER>).
  static Future<List<InstalledApp>> listApps({
    bool includeSystem = true,
  }) async {
    final r = await _ch.invokeListMethod<Map>('listApps', {
      'includeSystem': includeSystem,
    });
    return (r ?? []).map(InstalledApp.fromMap).toList();
  }

  /// Pack catalogue: every launcher app (system ones included) with its full
  /// icon cached as a PNG file in [dir] (paths, no bytes over the channel).
  /// Returns the apps (with `icon` path) and the number of visible launcher
  /// activities reported by Android.
  static Future<(List<(InstalledApp, String?)>, int)> appCatalog(
    String dir, {
    int size = 432,
  }) async {
    final r = await _ch.invokeMapMethod<String, Object?>('appCatalog', {
      'dir': dir,
      'size': size,
    });
    final list = ((r?['apps'] as List?) ?? []).cast<Map>();
    return (
      [for (final m in list) (InstalledApp.fromMap(m), m['icon'] as String?)],
      (r?['visible'] as num?)?.toInt() ?? list.length,
    );
  }

  /// APK of the installed N-Studio pack on this phone (or null).
  static Future<String?> devicePackSource() =>
      _ch.invokeMethod<String>('devicePackSource');

  /// Package/version of a pack APK file; a pack of this app makes the next
  /// build continue its version numbering.
  static Future<Map<String, dynamic>> devicePackArchiveInfo(
    String path,
  ) async =>
      (await _ch.invokeMapMethod<String, dynamic>('devicePackArchiveInfo', {
        'path': path,
      })) ??
      {};

  /// Removes the installed pack through Shizuku (only after the user agreed).
  static Future<void> devicePackUninstall() =>
      _ch.invokeMethod('devicePackUninstall');

  /// Removes what Android keeps of our uninstalled pack (Shizuku). True when nothing is left.
  static Future<bool> devicePackCleanup() async =>
      (await _ch.invokeMethod<bool>('devicePackCleanup')) ?? false;

  /// PNG icons for apps. When [glyphOnly] is true and the icon is adaptive
  /// with a transparent foreground, only the foreground layer is rendered.
  /// Missing icons come back as null.
  static Future<List<Uint8List?>> getIcons(
    List<InstalledApp> apps, {
    int size = 432,
    bool glyphOnly = true,
    bool unmasked = false,
    bool activePack = false,
  }) async {
    final r = await _ch.invokeListMethod<Object?>('getIcons', {
      'items': apps
          .map((a) => {'package': a.package, 'activity': a.activity})
          .toList(),
      'size': size,
      'glyphOnly': glyphOnly,
      'unmasked': unmasked,
      // display: the icon of the pack the launcher uses (stock when none)
      'activePack': activePack,
    });
    return (r ?? []).map((e) => e is Uint8List ? e : null).toList();
  }

  /// The icon pack the launcher uses now ({package, label}), or null when
  /// the launcher shows stock icons or does not tell (launchers without that setting).
  static Future<Map<String, dynamic>?> activeIconPack() async {
    final r = await _ch.invokeMapMethod<String, dynamic>('activeIconPack');
    return r;
  }

  /// Storage Access Framework: lets the user pick a folder. Returns a tree URI.
  static Future<String?> pickTree() => _ch.invokeMethod<String>('pickTree');

  /// Copies the content of a local directory into a SAF tree. Existing names
  /// are never overwritten (a numeric suffix is added). Returns files written.
  static Future<int> writeDirToTree(
    String treeUri,
    String srcDir, {
    String? subfolder,
  }) async =>
      (await _ch.invokeMethod<int>('writeDirToTree', {
        'treeUri': treeUri,
        'srcDir': srcDir,
        'subfolder': subfolder,
      })) ??
      0;

  /// Copies a SAF tree into a local folder (used to import folders on Android).
  static Future<int> copyTreeToDir(String treeUri, String destDir) async =>
      (await _ch.invokeMethod<int>('copyTreeToDir', {
        'treeUri': treeUri,
        'destDir': destDir,
      })) ??
      0;

  // ---------------------------------------------------------- automation

  static Future<Map<String, dynamic>> autoSyncStatus() async =>
      ((await _ch.invokeMethod<Map>('autoSyncStatus')) ?? {})
          .cast<String, dynamic>();

  static Future<Map<String, dynamic>> autoSyncSetEnabled(bool on) async =>
      ((await _ch.invokeMethod<Map>('autoSyncSetEnabled', {'enabled': on})) ??
              {})
          .cast<String, dynamic>();

  static Future<Map<String, dynamic>> autoSyncCheckNow() async =>
      ((await _ch.invokeMethod<Map>('autoSyncCheckNow')) ?? {})
          .cast<String, dynamic>();

  /// Follow the phone theme: the installed pack swaps its day and night icons when the theme changes.
  static Future<Map<String, dynamic>> followThemeSet(bool on) async =>
      ((await _ch.invokeMethod<Map>('followThemeSet', {'enabled': on})) ?? {})
          .cast<String, dynamic>();

  /// Calendar day of the installed pack: turns the daily refresh on or off.
  static Future<Map<String, dynamic>> calendarDailySet(bool on) async =>
      ((await _ch.invokeMethod<Map>('calendarDailySet', {'enabled': on})) ?? {})
          .cast<String, dynamic>();

  /// Hour (0..23) of the daily calendar refresh; -1 runs it at the first check.
  static Future<Map<String, dynamic>> calendarHourSet(int hour) async =>
      ((await _ch.invokeMethod<Map>('calendarHourSet', {'hour': hour})) ?? {})
          .cast<String, dynamic>();

  /// Hours between two checks (6, 12, 24) and "only while charging".
  static Future<Map<String, dynamic>> autoSyncScheduleSet(
    int hours,
    bool charging,
  ) async =>
      ((await _ch.invokeMethod<Map>('autoSyncScheduleSet', {
                'hours': hours,
                'charging': charging,
              })) ??
              {})
          .cast<String, dynamic>();

  /// Puts today's day into the installed pack now (Shizuku): {state, changed, day, message}.
  static Future<Map<String, dynamic>> calendarRefreshNow() async =>
      ((await _ch.invokeMethod<Map>('calendarRefreshNow')) ?? {})
          .cast<String, dynamic>();

  static Future<void> autoSyncClear([List<String>? components]) =>
      _ch.invokeMethod('autoSyncClear', {'components': components});

  /// Packages left out of the change check (replaces the whole list). Returns the status.
  static Future<Map<String, dynamic>> autoSyncIgnoredSet(
    List<String> packages,
  ) async =>
      ((await _ch.invokeMethod<Map>('autoSyncIgnoredSet', {
                'packages': packages,
              })) ??
              {})
          .cast<String, dynamic>();

  /// Packages with user-customized icons (separate from ignored apps). Local only.
  static Future<Map<String, dynamic>> autoSyncCustomSet(
    List<String> packages,
  ) async {
    if (!isAndroid) return const {};
    return ((await _ch.invokeMethod<Map>('autoSyncCustomSet', {
              'packages': packages,
            })) ??
            {})
        .cast<String, dynamic>();
  }

  static Future<bool> autoSyncClearNotification() =>
      _ok('autoSyncClearNotification');

  /// Posts a background consistency notification only if the app is backgrounded and [count] > 0.
  static Future<bool> notifyConsistency(int count) =>
      _ok('notifyConsistency', {'count': count});

  static Future<bool> clearConsistencyNotification() =>
      _ok('clearConsistencyNotification');

  /// Swaps the installed dual light/dark device pack to [dark] polarity via Shizuku.
  static Future<Map<String, dynamic>> devicePackRefreshTheme(bool dark) async {
    if (!isAndroid) return const {'state': 'unsupported'};
    try {
      return ((await _ch.invokeMethod<Map>('devicePackRefreshTheme', {
                'dark': dark,
              })) ??
              {})
          .cast<String, dynamic>();
    } catch (e) {
      return {'state': 'error', 'message': '$e'};
    }
  }

  /// Requests Android 13+ notification permission without enabling AutoSync.
  static Future<bool> requestNotificationPermission() =>
      _ok('requestNotificationPermission');

  // --- background notification while a batch runs (ProcessingService.kt) ---
  /// Starts the "Processing icons 0/total" notification. False when Android refuses or on other platforms.
  static Future<bool> processingStart(int total, {String source = 'studio'}) =>
      _ok('processingStart', {'total': total, 'source': source});

  /// Updates the notification. True when the user tapped Cancel on it since the last call.
  static Future<bool> processingProgress(
    int done,
    int total, {
    String source = 'studio',
  }) async {
    if (!isAndroid) return false;
    try {
      return (await _ch.invokeMethod<bool>('processingProgress', {
            'done': done,
            'total': total,
            'source': source,
          })) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Idempotent: safe to call when nothing runs.
  static Future<bool> processingStop() => _ok('processingStop');

  /// Stops the progress notification and posts the result (done, cancelled or failed).
  static Future<bool> processingDone({
    required bool ok,
    required bool cancelled,
    required int done,
    required int total,
    String source = 'studio',
    int reviewCount = 0,
    int protectedCount = 0,
    String? errorHint,
  }) => _ok('processingDone', {
    'ok': ok,
    'cancelled': cancelled,
    'done': done,
    'total': total,
    'source': source,
    'reviewCount': reviewCount,
    'protectedCount': protectedCount,
    if (errorHint != null && errorHint.isNotEmpty) 'errorHint': errorHint,
  });

  static void Function()? _onOpenedFile;
  static void Function(String action)? _onLaunchAction;
  static bool _handlerRegistered = false;

  static void _ensureHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'openedFile':
          _onOpenedFile?.call();
        case 'launchAction':
          final action = call.arguments as String?;
          if (action != null && action.isNotEmpty) {
            _onLaunchAction?.call(action);
          }
      }
    });
  }

  static void listenOpenedFile(void Function()? cb) {
    _onOpenedFile = cb;
    if (cb != null) _ensureHandler();
  }

  static void listenLaunchAction(void Function(String action)? cb) {
    _onLaunchAction = cb;
    if (cb != null) _ensureHandler();
  }

  static Future<bool> _ok(String method, [Map<String, Object?>? args]) async {
    if (!isAndroid) return false;
    try {
      await _ch.invokeMethod<Object?>(method, args);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// "builder" when the app was opened from the change notification.
  static Future<String?> takeLaunchAction() =>
      _ch.invokeMethod<String>('takeLaunchAction');

  static Future<bool> openHomeSettings() async =>
      (await _ch.invokeMethod<bool>('openHomeSettings')) ?? false;

  /// Widget Studio: the saved Quick apps and the pack status (see docs/WIDGETS.md).
  static Future<Map<String, dynamic>> widgetState() async =>
      ((await _ch.invokeMethod<Map>('widgetState')) ?? {})
          .cast<String, dynamic>();

  /// Saves the Quick apps (package, activity, label) with their PNG icons and refreshes the widgets.
  static Future<Map<String, dynamic>> widgetSaveConfig({
    required List<Map<String, String>> apps,
    required List<Uint8List?> icons,
    required int matched,
    required int total,
  }) async =>
      ((await _ch.invokeMethod<Map>('widgetSaveConfig', {
                'apps': apps,
                'icons': icons,
                'matched': matched,
                'total': total,
              })) ??
              {})
          .cast<String, dynamic>();

  static Future<bool> widgetPinSupported() async =>
      (await _ch.invokeMethod<bool>('widgetPinSupported')) ?? false;

  /// Asks the launcher to add a widget: kind 'status' or 'quick'. False when the launcher refuses.
  static Future<bool> widgetPin(String kind) async =>
      (await _ch.invokeMethod<bool>('widgetPin', {'kind': kind})) ?? false;

  /// Stores a custom widget on the native side: its JSON and its asset files
  /// (name to bytes). Kotlin draws it from there, without the Flutter engine.
  static Future<void> cwSave(String json, Map<String, Uint8List> assets) async {
    await _ch.invokeMethod<void>('cwSave', {'json': json, 'assets': assets});
  }

  /// Removes a custom widget from the native side.
  static Future<void> cwDelete(String id) async {
    await _ch.invokeMethod<void>('cwDelete', {'id': id});
  }

  /// Asks the launcher to add custom widget [id] to the home. False when it refuses.
  static Future<bool> cwPin(String id) async =>
      (await _ch.invokeMethod<bool>('cwPin', {'id': id})) ?? false;

  // --- icon pack on the phone + Shizuku (DevicePack.kt) ---
  /// Language of the Android-side texts (notifications, pack errors).
  static Future<void> setLanguage(String code) =>
      _ch.invokeMethod('setLanguage', {'code': code});

  static Future<String> shizukuState() async =>
      (await _ch.invokeMethod<String>('shizukuState')) ?? 'missing';
  static Future<bool> shizukuRequest() async =>
      (await _ch.invokeMethod<bool>('shizukuRequest')) ?? false;
  static Future<bool> openShizuku() async =>
      (await _ch.invokeMethod<bool>('openShizuku')) ?? false;
  static Future<Map<String, dynamic>> devicePackInfo() async =>
      Map<String, dynamic>.from(
        await _ch.invokeMethod<Map>('devicePackInfo') ?? {},
      );
  static Future<Map<String, dynamic>> devicePackBuild(
    String packDir,
    String name,
    String accent, {
    bool lightDark = false,
  }) async => Map<String, dynamic>.from(
    await _ch.invokeMethod<Map>('devicePackBuild', {
          'packDir': packDir,
          'name': name,
          'accent': accent,
          // light and dark icons: the base with night slots
          'lightDark': lightDark,
          // the viewer inside the pack follows the app's style and language
          'meta': {
            'style': AppState.I.appearance.style.name,
            'sub': S.packViewerSub('%1\$d', '%2\$d'),
            'search': S.packViewerSearch,
            'copy': S.packViewerCopy,
            'open': S.packViewerOpen,
            'copied': S.packViewerCopied,
            'filter_all': S.packViewerFilterAll,
            'filter_installed': S.packViewerFilterInstalled,
            'filter_missing': S.packViewerFilterMissing,
            'sort_name': S.packViewerSortName,
            'sort_installed': S.packViewerSortInstalled,
          },
        }) ??
        {},
  );
  static Future<Object?> devicePackInstall(
    String apk, {
    required bool shizuku,
  }) => _ch.invokeMethod('devicePackInstall', {'apk': apk, 'shizuku': shizuku});
  static Future<Map<String, dynamic>> devicePackApply() async =>
      Map<String, dynamic>.from(
        await _ch.invokeMethod<Map>('devicePackApply') ?? {},
      );
  static Future<String?> devicePackRestore() =>
      _ch.invokeMethod<String>('devicePackRestore');
  static Future<bool> openLauncherPicker() async =>
      (await _ch.invokeMethod<bool>('openLauncherPicker')) ?? false;

  // --- Shared SAF folder for Base <-> Beta pack sync (SharedPackStore.kt) ---
  static Future<Map<String, dynamic>?> sharedPackFolderGet() async {
    if (!Platform.isAndroid) return null;
    final res = await _ch.invokeMethod<Map>('sharedPackFolderGet');
    return res == null ? null : Map<String, dynamic>.from(res);
  }

  static Future<Map<String, dynamic>?> sharedPackFolderPick() async {
    if (!Platform.isAndroid) return null;
    final res = await _ch.invokeMethod<Map>('sharedPackFolderPick');
    return res == null ? null : Map<String, dynamic>.from(res);
  }

  static Future<void> sharedPackFolderClear() async {
    if (!Platform.isAndroid) return;
    await _ch.invokeMethod('sharedPackFolderClear');
  }

  static Future<bool> sharedPackWrite(String path) async {
    if (!Platform.isAndroid) return false;
    return (await _ch.invokeMethod<bool>('sharedPackWrite', {'path': path})) ??
        false;
  }

  static Future<String?> sharedPackRead() async {
    if (!Platform.isAndroid) return null;
    return _ch.invokeMethod<String>('sharedPackRead');
  }
}
