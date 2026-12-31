import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_model.dart';
import '../services/pack_suggest.dart';
import '../widgets/common.dart' show ChipSurface;
import '../widgets/menu_sheet.dart';
import '../widgets/secondary_dock.dart';
import 'extras_logic.dart';

/// Smart Icon Suggester: installed apps with no icon, each with up to three
/// icons of the pack that fit by name and package. One tap accepts a suggestion.
class IconSuggesterView extends StatelessWidget {
  const IconSuggesterView({
    super.key,
    required this.rows,
    required this.generated,
    required this.onAccept,
  });

  final List<PbRow> rows;
  final List<PbIcon> generated;
  final void Function(PbRow row, PbIcon icon) onAccept;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final missing = [
      for (final r in rows)
        if (r.original.id.startsWith('app:') &&
            !r.excluded &&
            r.generatedId == null)
          r,
    ];
    final used = {
      for (final r in rows)
        if (r.generatedId != null) r.generatedId!,
    };
    final candidates = [
      for (final g in generated)
        CandidateIcon(
          id: g.id,
          label: g.title,
          package: g.package,
          file: g.file,
        ),
    ];
    final byId = {for (final g in generated) g.id: g};
    final suggestions = suggestForMissing(
      missing: [
        for (final r in missing)
          MissingApp(
            key: r.original.key,
            label: r.original.title,
            package: r.original.package,
          ),
      ],
      candidates: candidates,
      usedIds: used,
    );

    if (missing.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Text(
            S.xtSugEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(color: t.text2),
          ),
        ),
      );
    }
    final firstMatch = () {
      for (final r in missing) {
        final picks = suggestions[r.original.key] ?? const [];
        for (final s in picks) {
          final icon = byId[s.candidate.id];
          if (icon != null) return (r, icon);
        }
      }
      return null;
    }();
    final matchCount = missing
        .where((r) => (suggestions[r.original.key] ?? const []).isNotEmpty)
        .length;

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.lg,
            AppSpace.lg,
            secondaryDockScrollBottom(context),
          ),
          children: [
        SheetSectionLabel(S.xtSugTitle),
        Text(
          S.xtSugSub,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: t.text2),
        ),
        const SizedBox(height: AppSpace.md),
        for (final r in missing)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.sm),
            child: SheetCard(
              key: ValueKey('sug-${r.original.key}'),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      r.original.image(size: 36),
                      const SizedBox(width: AppSpace.md),
                      Expanded(
                        child: Text(
                          r.original.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                  ..._options(
                    context,
                    r,
                    suggestions[r.original.key] ?? const [],
                    byId,
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
        Positioned(
          left: AppSpace.lg,
          right: AppSpace.lg,
          bottom: secondaryDockBottom(context),
          child: SecondaryDock(
            centerIcon: Icons.auto_awesome_rounded,
            centerLabel: matchCount > 0
                ? '${S.xtSugAccept} · $matchCount'
                : S.xtSugTitle,
            centerActive: firstMatch != null,
            onCenterTap: firstMatch == null
                ? null
                : () => onAccept(firstMatch.$1, firstMatch.$2),
            moreTooltip: S.altreAzioni,
            onMoreTap: () => showMenuSheet<void>(
              context,
              title: S.xtSugTitle,
              rows: (sheet) => [
                MenuRow(
                  icon: Icons.info_outline_rounded,
                  title: '${missing.length} · ${S.xtSugTitle}',
                  onTap: () => Navigator.of(sheet).pop(),
                ),
                if (firstMatch != null)
                  MenuRow(
                    icon: Icons.check_rounded,
                    title: S.xtSugAccept,
                    onTap: () {
                      Navigator.of(sheet).pop();
                      onAccept(firstMatch.$1, firstMatch.$2);
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _options(
    BuildContext context,
    PbRow r,
    List<Suggestion> picks,
    Map<String, PbIcon> byId,
  ) {
    if (picks.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.sm),
          child: Text(
            S.xtSugNone,
            style: TextStyle(color: context.tokens.text2),
          ),
        ),
      ];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(top: AppSpace.sm),
        child: Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            for (final s in picks)
              if (byId[s.candidate.id] case final icon?)
                ChipSurface(
                  key: ValueKey('sug-accept-${r.original.key}-${icon.id}'),
                  onTap: () => onAccept(r, icon),
                  padding: const EdgeInsets.only(
                    left: AppSpace.xs,
                    right: AppSpace.lg,
                  ),
                  child: Tooltip(
                    message: S.xtSugAccept,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        icon.image(size: 24),
                        const SizedBox(width: AppSpace.sm),
                        Flexible(
                          child: Text(
                            icon.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    ];
  }
}
