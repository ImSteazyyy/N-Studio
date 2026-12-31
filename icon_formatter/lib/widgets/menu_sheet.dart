import 'dart:async';
import 'package:flutter/material.dart';
import '../app/design_tokens.dart';
import '../app/theme.dart';
import '../services/haptics.dart';
import 'liquid_glass.dart' show showAppSheet;

/// The one menu look of the app: a glass sheet with a title (and an optional
/// count chip), grouped sections and rows of 56 dp. Every menu (Studio "...",
/// Pack "Altro", Widget tab, export and import choices, item menus) is built
/// from [showMenuSheet], [MenuSection] and [MenuRow], so a scan test can hold
/// the rest of the app to it.

/// Opens a menu sheet titled [title], with [count] in a chip on its right when
/// given. [rows] builds the body; a row closes the sheet by popping its own
/// value. Null when the sheet is dismissed.
Future<T?> showMenuSheet<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  int? count,
  required List<Widget> Function(BuildContext sheet) rows,
}) {
  unawaited(Haptics.selection());
  return showAppSheet<T>(
    context: context,
    isScrollControlled: true,
    maxFraction: 0.90,
    builder: (sheet) {
      final isDark = Theme.of(sheet).brightness == Brightness.dark;
      final t = sheet.tokens;
      final sheetBg = isDark ? t.card : t.card;
      final cardBg = isDark ? t.raised : t.control;
      final hairline = t.text.withValues(alpha: 0.06);

      // Automatically wrap consecutive MenuRow items inside a single rounded 20dp
      // grouped card with 1px hairlines, matching the approved More 2 mockup exactly.
      List<Widget> groupRows(List<Widget> raw) {
        final out = <Widget>[];
        var buf = <Widget>[];
        void flush() {
          if (buf.isEmpty) return;
          out.add(
            Container(
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(20),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < buf.length; i++) ...[
                    if (i > 0) Container(height: 1, color: hairline),
                    buf[i],
                  ],
                ],
              ),
            ),
          );
          buf = <Widget>[];
        }

        for (final w in raw) {
          if (w is MenuRow) {
            buf.add(w);
          } else {
            flush();
            out.add(w);
          }
        }
        flush();
        return out;
      }

      return Container(
        color: sheetBg,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title.isNotEmpty || count != null)
              _MenuHeader(title: title, count: count),
            if (subtitle != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.sm,
                  0,
                  AppSpace.sm,
                  AppSpace.sm,
                ),
                child: Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppType.label, color: Palette.text2),
                ),
              ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: groupRows(rows(sheet)),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Title at [UiText.sheetTitle] (22 dp, bold) with an optional count chip.
class _MenuHeader extends StatelessWidget {
  const _MenuHeader({required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: count != null ? 48 : 0,
            ),
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'InstrumentSerif',
                  fontSize: 30,
                  fontWeight: FontWeight.w400,
                  letterSpacing: -0.2,
                  height: 1.05,
                  color: t.text,
                ),
              ),
            ),
          ),
          if (count != null)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                key: const ValueKey('menu-count'),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.sm,
                  vertical: AppSpace.xs,
                ),
                decoration: BoxDecoration(
                  color: t.control,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: FontWeight.w600,
                    color: t.text2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A group header inside a menu ("Selection", "Cleaning"): semibold 14 dp in
/// the secondary text colour, 12 dp above and 4 dp below, no tiny caps.
class MenuSection extends StatelessWidget {
  const MenuSection(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.sm,
      AppSpace.md,
      AppSpace.sm,
      AppSpace.xs,
    ),
    child: Semantics(
      header: true,
      child: Center(
        child: Text(
          title.toUpperCase(),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.66,
            color: context.tokens.text3,
          ),
        ),
      ),
    ),
  );
}

/// One row of a menu sheet: a tonal disc with the icon, a verb [title], a
/// one-line [subtitle] (on a disabled row, the reason it is not available),
/// and a trailing chevron, check mark or [trailing] control. 56 dp at least.
class MenuRow extends StatelessWidget {
  const MenuRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.destructive = false,
    this.selected = false,
    this.trailing,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// Null disables the row (the subtitle then says why).
  final VoidCallback? onTap;

  /// Removes or clears data: the danger colour, listed last by the callers.
  final bool destructive;

  /// Shows a check mark (choice menus).
  final bool selected;

  /// Replaces the default chevron (a value, a switch, ...).
  final Widget? trailing;

  /// A count shown before the trailing control ("3").
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final enabled = onTap != null;
    final tint = !enabled
        ? t.text3
        : destructive
        ? Palette.danger
        : t.text;
    final iconColor = !enabled
        ? t.text3
        : destructive
        ? Palette.danger
        : t.text2;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: InkWell(
          key: ValueKey('menu-$title'),
          onTap: onTap,
          child: Semantics(
            button: true,
            enabled: enabled,
            label: subtitle == null || subtitle!.isEmpty
                ? title
                : '$title. $subtitle',
            excludeSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: AppSpace.sm,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: iconColor),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: tint,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(
                            subtitle!,
                            softWrap: true,
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              color: Palette.text2,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: AppSpace.sm),
                    Text(
                      badge!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: Palette.text2,
                      ),
                    ),
                  ],
                  if (selected)
                    Padding(
                      padding: const EdgeInsets.only(left: AppSpace.sm),
                      child: Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: Palette.selection,
                      ),
                    ),
                  if (trailing != null)
                    Padding(
                      padding: const EdgeInsets.only(left: AppSpace.sm),
                      child: trailing,
                    )
                  else if (enabled && !selected)
                    Padding(
                      padding: const EdgeInsets.only(left: AppSpace.xs),
                      child: Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: t.text3,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
