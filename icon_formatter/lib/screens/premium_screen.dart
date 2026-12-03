import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../services/premium_service.dart';
import '../widgets/common.dart';
import '../widgets/n_components.dart';

/// Opens the Premium paywall if Pro is not yet active; returns whether Pro is
/// now unlocked.
Future<bool> requirePremium(
  BuildContext context, {
  ProFeature? feature,
}) async {
  if (PremiumService.I.isGithubBuild || PremiumService.I.isPro) return true;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PremiumScreen(highlight: feature),
    ),
  );
  return PremiumService.I.isPro;
}

/// Compact pill marking a Pro-only feature.
class ProBadge extends StatelessWidget {
  const ProBadge({super.key});

  @override
  Widget build(BuildContext context) {
    if (PremiumService.I.isGithubBuild) return const SizedBox.shrink();
    final t = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: t.accentRed.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: t.accentRed.withValues(alpha: 0.4)),
      ),
      child: Text(
        S.proBadge,
        style: TextStyle(
          fontSize: AppType.caption,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: t.accentRed,
        ),
      ),
    );
  }
}

/// Dedicated N-Studio Pro screen, accessible from Settings and locked triggers.
class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key, this.highlight});

  final ProFeature? highlight;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final items = <(ProFeature, IconData, String)>[
      (ProFeature.wallpaperPro, Icons.wallpaper_rounded, S.proFeatWall),
      (ProFeature.shapeStudio, Icons.crop_square_rounded, S.proFeatShape),
      (ProFeature.nipProjects, Icons.inventory_2_outlined, S.proFeatNip),
      (ProFeature.smartDock, Icons.dock_rounded, S.proFeatDock),
      (ProFeature.widgetStudio, Icons.widgets_outlined, S.proFeatWidget),
    ];

    return pageWithHeader(
      context,
      S.proTitle,
      ListenableBuilder(
        listenable: Listenable.merge([PremiumService.I, AppState.I]),
        builder: (context, _) {
          final pro = PremiumService.I.isPro;
          final busy = PremiumService.I.busy;
          final dev = AppState.I.developerMode;

          return SingleChildScrollView(
            padding: dockPadding(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Glass(
                  radius: AppRadius.card,
                  padding: const EdgeInsets.all(AppSpace.xl),
                  child: Column(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: t.accentRed.withValues(alpha: 0.14),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          pro
                              ? Icons.verified_rounded
                              : Icons.workspace_premium_rounded,
                          size: 28,
                          color: t.accentRed,
                        ),
                      ),
                      const SizedBox(height: AppSpace.md),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            S.proTitle,
                            style: UiText.sheetTitle(context),
                          ),
                          const SizedBox(width: AppSpace.sm),
                          const ProBadge(),
                        ],
                      ),
                      const SizedBox(height: AppSpace.sm),
                      Text(
                        pro ? S.proSettingsSubActive : S.proSubtitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppType.body,
                          color: t.text2,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                NSectionHeader(S.proProHeader),
                Glass(
                  radius: AppRadius.card,
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.lg,
                    vertical: AppSpace.md,
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: AppSpace.lg,
                            color: t.handle.withValues(alpha: 0.3),
                          ),
                        _FeatureRow(
                          icon: items[i].$2,
                          text: items[i].$3,
                          highlighted: highlight == items[i].$1,
                          unlocked: pro,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                NSectionHeader(S.proFreeHeader),
                Glass(
                  radius: AppRadius.card,
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: Text(
                    S.proFreeList,
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: t.text2,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.xl),
                if (!pro) ...[
                  NPrimaryButton(
                    key: const ValueKey('pro-unlock-btn'),
                    label: PremiumService.I.productPrice != null
                        ? '${S.proUnlockBtn} (${PremiumService.I.productPrice})'
                        : S.proUnlockBtn,
                    icon: Icons.lock_open_rounded,
                    busy: busy,
                    expand: true,
                    onPressed: busy
                        ? null
                        : () async {
                            final ok = await PremiumService.I.purchase();
                            if (!context.mounted) return;
                            if (ok) {
                              showMsg(context, S.proUnlockedMsg);
                            } else {
                              showMsg(context, S.proPlayPending);
                            }
                          },
                  ),
                  const SizedBox(height: AppSpace.sm),
                  NSecondaryButton(
                    key: const ValueKey('pro-restore-btn'),
                    label: S.proRestoreBtn,
                    expand: true,
                    onPressed: busy
                        ? null
                        : () async {
                            final ok = await PremiumService.I.restore();
                            if (!context.mounted) return;
                            showMsg(
                              context,
                              ok ? S.proUnlockedMsg : S.proRestoreNone,
                            );
                          },
                  ),
                ],
                if (dev) ...[
                  const SizedBox(height: AppSpace.md),
                  NSecondaryButton(
                    key: const ValueKey('pro-dev-toggle'),
                    label: pro ? S.proDevLock : S.proDevUnlock,
                    expand: true,
                    onPressed: () => PremiumService.I.setPro(!pro),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow({
    required this.icon,
    required this.text,
    required this.highlighted,
    required this.unlocked,
  });

  final IconData icon;
  final String text;
  final bool highlighted;
  final bool unlocked;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      children: [
        Icon(
          icon,
          size: 20,
          color: highlighted ? t.accentRed : t.text2,
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: AppType.body,
              fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400,
              color: t.text,
            ),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        Icon(
          unlocked ? Icons.check_circle_rounded : Icons.lock_outline_rounded,
          size: 18,
          color: unlocked ? t.accentRed : t.text3,
        ),
      ],
    );
  }
}
