import '../services/platform_service.dart' show InstalledApp;
import '../src/rust/api/engine.dart' show IconPackApp;

/// Packages of the clock apps of the common launchers.
const kClockPackages = {
  'com.google.android.deskclock',
  'com.android.deskclock',
  'com.sec.android.app.clockpackage',
};

/// A launcher app that is a clock: one of [kClockPackages], or a label or
/// activity name with "clock" in it (other launchers, other languages of the
/// package name stay out: they need a known package).
bool isClockApp({
  required String package,
  required String label,
  required String activity,
}) {
  if (kClockPackages.contains(package)) return true;
  return '$label $activity'.toLowerCase().contains('clock');
}

/// Pack entries of the clock apps installed here: one dynamic clock per app,
/// mapped by its real package and launcher activity. An app that already has
/// an icon in the pack ([ownPackages]) keeps its own icon, so it gets none.
/// [plate] and [glyph] are 0xRRGGBB colours of the current look.
List<IconPackApp> clockPackApps({
  required Iterable<InstalledApp> installed,
  required Set<String> ownPackages,
  required int plate,
  required int glyph,
}) {
  final seen = <String>{};
  return [
    for (final a in installed)
      if (a.activity.isNotEmpty &&
          !ownPackages.contains(a.package) &&
          isClockApp(
            package: a.package,
            label: a.label,
            activity: a.activity,
          ) &&
          seen.add(a.key))
        IconPackApp(
          label: a.label,
          package: a.package,
          activity: a.activity,
          png: '',
          clock: true,
          clockPlate: plate,
          clockGlyph: glyph,
        ),
  ];
}
