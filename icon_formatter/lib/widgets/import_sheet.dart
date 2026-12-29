import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../l10n/strings.dart';
import 'liquid_glass.dart';
import 'menu_sheet.dart';
import 'n_components.dart';
import 'pack_rows.dart';
import '../app/design_tokens.dart';

/// One row of the import sheet: [value] is what the sheet returns when tapped.
class ImportEntry<T> {
  const ImportEntry({
    required this.value,
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final T value;
  final IconData icon;
  final String title;
  final String? subtitle;
}

/// The one import sheet, shared by Studio and the Icons tab: one row per
/// source, one tap picks a source and closes the sheet with its value.
class ImportSheet<T> extends StatelessWidget {
  const ImportSheet({super.key, required this.entries, this.title});

  final List<ImportEntry<T>> entries;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, AppSpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title ?? S.ux3iImportTitle,
            textAlign: TextAlign.center,
            style: UiText.sheetTitle(context),
          ),
          const SizedBox(height: AppSpace.sm),
          for (final e in entries)
            MenuRow(
              key: ValueKey('import-${e.value}'),
              icon: e.icon,
              title: e.title,
              subtitle: e.subtitle,
              onTap: () => Navigator.pop(context, e.value),
            ),
        ],
      ),
    );
  }
}

/// Opens [ImportSheet] as a glass sheet; null when it is dismissed.
Future<T?> showImportSheet<T>(
  BuildContext context,
  List<ImportEntry<T>> entries,
) {
  return showMenuSheet<T>(
    context,
    title: S.ux3iImportTitle,
    rows: (sheet) {
      final out = <Widget>[];
      for (var i = 0; i < entries.length; i += 2) {
        final left = _ImportBentoCard<T>(
          entry: entries[i],
          onTap: () => Navigator.of(sheet).pop<T>(entries[i].value),
        );
        final right = i + 1 < entries.length
            ? _ImportBentoCard<T>(
                entry: entries[i + 1],
                onTap: () => Navigator.of(sheet).pop<T>(entries[i + 1].value),
              )
            : const SizedBox.shrink();
        if (i > 0) out.add(const SizedBox(height: AppSpace.sm));
        out.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(child: right),
                ],
              ),
            ),
          ),
        );
      }
      return out;
    },
  );
}

class _ImportBentoCard<T> extends StatelessWidget {
  const _ImportBentoCard({required this.entry, required this.onTap});

  final ImportEntry<T> entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('import-${entry.value}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: t.control,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Icon(entry.icon, size: 20, color: t.text),
                    ),
                    Icon(
                      Icons.arrow_outward_rounded,
                      size: 16,
                      color: t.text3,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.md),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    if (entry.subtitle != null) ...[
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        entry.subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: t.text3,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What the review imports: every icon of the pack with its calendar and
/// clock assignment (all), only the calendar day icons, or only the clock.
enum ImportMode { all, calendarOnly, clockOnly }

/// The review's answer. [placeOnly] means the icons are already sized: they
/// are placed, not cut out nor recoloured (only with [ImportMode.all]).
class ImportChoice {
  const ImportChoice({
    this.mode = ImportMode.all,
    this.placeOnly = false,
    this.installedOnly = false,
  });

  final ImportMode mode;
  final bool placeOnly;

  /// Only the icons of apps installed on this phone (see installed_icons.dart).
  final bool installedOnly;

  /// The icons of the pack are imported.
  bool get images => mode == ImportMode.all;

  /// The calendar day icons are imported.
  bool get calendar => mode != ImportMode.clockOnly;

  /// The clock is switched on.
  bool get clock => mode != ImportMode.calendarOnly;
}

/// Runs the parts of [choice] through the given functions and calls nothing
/// the choice leaves out. Studio passes the real Studio calls; tests pass fakes.
Future<void> applyImportChoice<I, D>(
  ImportChoice choice, {
  required List<I> images,
  required List<D> days,
  required int clocks,
  required Future<void> Function(List<I> images, {required bool placeOnly})
  addImages,
  required void Function(List<D> days) addCalendar,
  required void Function() turnClockOn,
}) async {
  if (choice.images && images.isNotEmpty) {
    await addImages(images, placeOnly: choice.placeOnly);
  }
  if (choice.calendar && days.isNotEmpty) addCalendar(days);
  if (choice.clock && clocks > 0) turnClockOn();
}

/// The review step before anything is imported: what was found, the
/// import mode for a pack (all icons, only calendar, only clock), the
/// "already sized" switch and one "Import" button. Returns the choice, or
/// null when cancelled.
Future<ImportChoice?> showImportReview(
  BuildContext context, {
  required int icons,
  required int calendarDays,
  required int calendarApps,
  int clockApps = 0,
  bool placeOnlyOffered = true,
  int? installedIcons,
}) {
  return showAppSheet<ImportChoice>(
    context: context,
    builder: (ctx) => ImportReview(
      icons: icons,
      calendarDays: calendarDays,
      calendarApps: calendarApps,
      clockApps: clockApps,
      placeOnlyOffered: placeOnlyOffered,
      installedIcons: installedIcons,
    ),
  );
}

class ImportReview extends StatefulWidget {
  const ImportReview({
    super.key,
    required this.icons,
    required this.calendarDays,
    required this.calendarApps,
    this.clockApps = 0,
    this.placeOnlyOffered = true,
    this.installedIcons,
  });

  final int icons;
  final int calendarDays;
  final int calendarApps;
  final int clockApps;
  final bool placeOnlyOffered;

  /// How many icons belong to apps installed here; null when the source is
  /// not an icon pack with an appfilter, so the toggle is not offered.
  final int? installedIcons;

  @override
  State<ImportReview> createState() => _ImportReviewState();
}

/// The "only installed apps" choice of this session (not persisted).
bool? _installedOnlyThisSession;

/// Forgets the session choice; for tests.
void forgetInstalledOnlyChoice() => _installedOnlyThisSession = null;

class _ImportReviewState extends State<ImportReview> {
  ImportMode _mode = ImportMode.all;
  bool _placeOnly = false;
  late bool _installedOnly;

  @override
  void initState() {
    super.initState();
    final found = widget.installedIcons ?? 0;
    _installedOnly = found > 0 && (_installedOnlyThisSession ?? true);
  }

  @override
  Widget build(BuildContext context) {
    final all = _mode == ImportMode.all;
    final isPack = widget.calendarDays > 0 || widget.clockApps > 0;
    final installed = widget.installedIcons;
    final offered = installed != null && all;
    final filtering = offered && installed > 0 && _installedOnly;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xs,
        AppSpace.xl,
        AppSpace.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            S.ux3iReviewTitle,
            textAlign: TextAlign.center,
            style: UiText.sheetTitle(context),
          ),
          const SizedBox(height: AppSpace.md),
          if (offered && installed == 0)
            PackRow(
              key: const ValueKey('import-installed-none'),
              icon: Icons.info_outline_rounded,
              title: S.ux3iInstalledNone(widget.icons),
            )
          else if (filtering)
            PackRow(
              key: const ValueKey('import-installed-count'),
              icon: Icons.image_outlined,
              title: S.ux3iInstalledCount(installed, widget.icons),
            )
          else if (widget.icons > 0 && all)
            PackRow(
              icon: Icons.image_outlined,
              title: S.ux3iFoundIcons(widget.icons),
            ),
          if (offered && installed > 0)
            NToggleTile(
              key: const ValueKey('import-installed-only'),
              icon: Icons.phone_android_rounded,
              title: S.ux3iInstalledOnly,
              value: _installedOnly,
              onChanged: (v) {
                _installedOnlyThisSession = v;
                setState(() => _installedOnly = v);
              },
            ),
          if (widget.icons > 0 && all && widget.placeOnlyOffered)
            NToggleTile(
              key: const ValueKey('import-place-only'),
              icon: Icons.crop_free_rounded,
              title: S.ux3iOnlyPlaceToggle,
              value: _placeOnly,
              onChanged: (v) => setState(() => _placeOnly = v),
            ),
          if (widget.calendarDays > 0)
            PackRow(
              key: const ValueKey('import-calendar'),
              icon: Icons.calendar_month_outlined,
              title: S.ux3iCalendarFound(widget.calendarDays),
              subtitle: S.ux3iCalendarSub(widget.calendarApps),
            ),
          if (widget.clockApps > 0)
            PackRow(
              key: const ValueKey('import-clock'),
              icon: Icons.schedule_rounded,
              title: S.ux3iClockFound(widget.clockApps),
              subtitle: S.ux3iClockSub,
            ),
          if (isPack) ...[
            const SizedBox(height: AppSpace.md),
            Text(
              S.ux3iImportMode,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppType.body, color: Palette.text2),
            ),
            const SizedBox(height: AppSpace.xs),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: NSegmented<ImportMode>(
                key: const ValueKey('import-mode'),
                selected: _mode,
                onChanged: (v) => setState(() => _mode = v),
                segments: [
                  NSegment(ImportMode.all, S.ux3iModeAll),
                  if (widget.calendarDays > 0)
                    NSegment(ImportMode.calendarOnly, S.ux3iModeCalendar),
                  if (widget.clockApps > 0)
                    NSegment(ImportMode.clockOnly, S.ux3iModeClock),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: NPrimaryButton.height,
                  child: NSecondaryButton(
                    key: const ValueKey('import-cancel'),
                    label: S.annulla,
                    expand: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: NPrimaryButton(
                  key: const ValueKey('import-confirm'),
                  onPressed: () => Navigator.pop(
                    context,
                    ImportChoice(
                      mode: _mode,
                      placeOnly: _placeOnly,
                      installedOnly: filtering,
                    ),
                  ),
                  label: S.ux3iImportBtn,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
