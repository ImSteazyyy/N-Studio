import 'package:flutter/material.dart';

import 'menu_sheet.dart';

/// One row of a [showGlassMenu] menu.
class GlassMenuItem<T> {
  const GlassMenuItem({
    required this.value,
    required this.label,
    this.icon,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
    this.selected = false,
    this.section = false,
  });
  final T value;

  /// Group title (not tappable): splits the menu into purpose groups.
  final bool section;
  final String label;
  final IconData? icon;
  final String? subtitle;
  final bool destructive;
  final bool enabled;

  /// Shows a check mark (choice menus).
  final bool selected;
}

/// Screen rectangle of the widget owning [context] (menu anchor).
Rect anchorOf(BuildContext context) {
  final box = context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return Rect.zero;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// A menu of [items] as a [showMenuSheet]: one row per item, section rows as
/// group headers. [anchor] is kept for the callers; the sheet is not anchored.
Future<T?> showGlassMenu<T>(
  BuildContext context, {
  required Rect anchor,
  required List<GlassMenuItem<T>> items,
  String? title,
}) {
  return showMenuSheet<T>(
    context,
    title: title ?? '',
    rows: (sheet) => [
      for (final it in items)
        if (it.section)
          MenuSection(it.label)
        else
          MenuRow(
            icon: it.icon ?? Icons.more_horiz_rounded,
            title: it.label,
            subtitle: it.subtitle,
            destructive: it.destructive,
            selected: it.selected,
            onTap: it.enabled
                ? () => Navigator.of(sheet).pop<T>(it.value)
                : null,
          ),
    ],
  );
}
