import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import 'common.dart';

/// Height of every search bar: the field and the filter disc beside it.
const double kSearchBarH = kButtonHeight;

const _pill = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(kSearchBarH / 2)),
  borderSide: BorderSide.none,
);

/// The one search bar of the app (Icons, Studio, Your apps and every list).
///
/// A [kSearchBarH] pill on the card surface with a search icon, the text and a
/// clear (x) button while there is text. The optional filter is a circle of the
/// same height on the same surface beside the field, with a dot in
/// [Palette.selection] while a filter is active.
///
/// Put it in a [SolidSearchHeader] (pinned band with a soft fade), or in any
/// Row/Column. Keep [controller] owned by the caller and let [onChanged] filter
/// the list. [onClear] runs after the field is cleared.
class AppSearchField extends StatefulWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.onClear,
    this.onFilter,
    this.filterOn = false,
    this.filterTooltip,
    this.fieldKey,
    this.filterKey,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback? onClear;

  /// Opens the filter / sort sheet. Null hides the filter button.
  final VoidCallback? onFilter;

  /// True while a filter or a sort other than the default is active (dot).
  final bool filterOn;
  final String? filterTooltip;
  final Key? fieldKey;
  final Key? filterKey;

  @override
  State<AppSearchField> createState() => _AppSearchFieldState();
}

class _AppSearchFieldState extends State<AppSearchField> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_redraw);
  }

  @override
  void didUpdateWidget(covariant AppSearchField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_redraw);
      widget.controller.addListener(_redraw);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_redraw);
    super.dispose();
  }

  // the clear button follows the text
  void _redraw() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final field = Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: kSearchBarH,
        // the pill look lives in a local input theme (the screens may not
        // override the field decoration, see input_decoration_test)
        child: Theme(
          data: Theme.of(context).copyWith(
            inputDecorationTheme: Theme.of(context).inputDecorationTheme
                .copyWith(
                  filled: true,
                  fillColor: context.tokens.card,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.md,
                  ),
                  border: _pill,
                  enabledBorder: _pill,
                  focusedBorder: _pill,
                  disabledBorder: _pill,
                ),
          ),
          child: TextField(
            key: w.fieldKey,
            controller: w.controller,
            onChanged: w.onChanged,
            decoration: InputDecoration(
              hintText: w.hint,
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: w.controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: S.cancellaRicerca,
                      icon: const Icon(Icons.close_rounded, size: 20),
                      onPressed: () {
                        w.controller.clear();
                        w.onChanged('');
                        w.onClear?.call();
                      },
                    ),
            ),
          ),
        ),
      ),
    );
    if (w.onFilter == null) return field;
    return Row(
      children: [
        Expanded(child: field),
        const SizedBox(width: AppSpace.sm),
        _FilterButton(
          key: w.filterKey,
          tooltip: w.filterTooltip ?? w.hint,
          on: w.filterOn,
          onTap: w.onFilter!,
        ),
      ],
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    super.key,
    required this.tooltip,
    required this.on,
    required this.onTap,
  });
  final String tooltip;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: on,
        label: tooltip,
        excludeSemantics: true,
        child: SizedBox(
          width: kButtonHeight,
          height: kButtonHeight,
          child: Material(
            color: context.tokens.card,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // sort and filter: its own icon, not the Customize one (tune)
                  Icon(
                    Icons.filter_list_rounded,
                    color: on ? Palette.selection : Palette.text,
                  ),
                  if (on)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: Palette.selection,
                          shape: BoxShape.circle,
                        ),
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
