import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/models.dart';
import '../app/nav_metrics.dart';
import '../app/nav_pill.dart';
import '../app/preset_names.dart';
import '../app/state.dart';
import '../app/storage.dart';
import '../app/design_tokens.dart';
import '../services/bg_removal_service.dart';
import '../services/haptics.dart';
import '../services/nip_service.dart' show kNipExtension;
import '../services/platform_service.dart';
import '../src/rust/api/engine.dart';
import '../widgets/ai_mask.dart';
import '../widgets/common.dart';
import '../widgets/feature_guide_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/nip_dialogs.dart';
import '../widgets/legal_dialog.dart';
import '../widgets/theme_reveal.dart';
import '../widgets/tour2_visibility.dart';
import 'bases_screen.dart';
import 'pack/pb_controller.dart';
import 'premium_screen.dart';
import 'settings_extras.dart';
import 'settings_whats_new.dart';
import '../services/premium_service.dart';
import '../l10n/strings.dart';
import '../app/app_version.dart';

const appVersion = kAppVersion;

enum SettingsCat { appearance, processing, bases, pack, export, system }

extension on SettingsCat {
  String get label => switch (this) {
    SettingsCat.appearance => S.appearance,
    SettingsCat.processing => S.settingsScontornoAi,
    SettingsCat.bases => S.baseIcons,
    SettingsCat.pack => S.settingsPackCoerenza,
    SettingsCat.export => S.export,
    SettingsCat.system => S.system,
  };

  IconData get icon => switch (this) {
    SettingsCat.appearance => Icons.palette_outlined,
    SettingsCat.processing => Icons.auto_fix_high_outlined,
    SettingsCat.bases => Icons.crop_square_outlined,
    SettingsCat.pack => Icons.auto_awesome_mosaic_outlined,
    SettingsCat.export => Icons.ios_share_outlined,
    SettingsCat.system => Icons.memory_outlined,
  };

  String get subtitle => switch (this) {
    SettingsCat.appearance => '${S.comodoTema} · ${S.lingua} · 3/5 tab',
    SettingsCat.processing => '${S.ux1a2Ritaglio} · ${S.aiEnhancerNaturale}',
    SettingsCat.bases => 'Squircle · Circle · Calendar',
    SettingsCat.pack => S.ux1a2AvanzateSub,
    SettingsCat.export => '${S.packNome} · PNG · .nip',
    SettingsCat.system => 'Shizuku · ${S.bkTitolo} · ${S.cache}',
  };
}

/// Settings: home (title, profile card, two-column grid of categories)
/// and category pages pushed on a nested navigator, so the floating bar /
/// sidebar stay visible and Android back returns to the home.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.initial});

  final SettingsCat? initial;

  @override
  State<SettingsScreen> createState() => SettingsScreenState();
}

class SettingsScreenState extends State<SettingsScreen> {
  final _nav = GlobalKey<NavigatorState>();

  void open(SettingsCat c) {
    final nav = _nav.currentState;
    if (nav == null) return;
    nav.popUntil((r) => r.isFirst);
    nav.push(_route(c));
  }

  Route<void> _route(SettingsCat c) => MaterialPageRoute(
    settings: RouteSettings(name: c.name),
    builder: (_) => _CatPage(cat: c),
  );

  @override
  void initState() {
    super.initState();
    if (widget.initial != null)
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => open(widget.initial!),
      );
  }

  @override
  Widget build(BuildContext context) {
    return NavigatorPopHandler(
      onPopWithResult: (_) => _nav.currentState?.maybePop(),
      child: Navigator(
        key: _nav,
        onGenerateRoute: (_) => MaterialPageRoute(
          builder: (_) =>
              _SettingsHome(onOpen: (c) => _nav.currentState!.push(_route(c))),
        ),
      ),
    );
  }
}

class _SettingsHome extends StatelessWidget {
  const _SettingsHome({required this.onOpen});

  final ValueChanged<SettingsCat> onOpen;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: AppState.I,
        builder: (context, _) {
          final groups = <(String, List<SettingsCat>)>[
            (
              S.settingsGruppoIconePack,
              [
                SettingsCat.processing,
                SettingsCat.bases,
                SettingsCat.export,
              ],
            ),
            (
              S.settingsGruppoAppSistema,
              [SettingsCat.appearance, SettingsCat.system],
            ),
          ];
          final st = AppState.I;
          final backupDue = backupReminderDue(
            changes: st.backupChanges,
            lastBackupMs: st.lastBackupMs,
            snoozeUntilMs: st.snoozeUntilMs,
            nowMs: DateTime.now().millisecondsSinceEpoch,
          );
          return ListView(
            padding: EdgeInsets.fromLTRB(
              pageGutter(context),
              AppSpace.xs,
              pageGutter(context),
              MediaQuery.paddingOf(context).bottom +
                  NavMetrics.current.stackH +
                  AppSpace.xxl +
                  24,
            ),
            children: [
              LargeHeader(S.impostazioni),
              const SettingsUpdateCard(),
              if (!PremiumService.I.isGithubBuild) const _PremiumCard(),
              const SizedBox(height: AppSpace.sm),
              if (backupDue) ...[
                const _BackupCard(),
                const SizedBox(height: AppSpace.sm),
              ],
              for (final (title, cats) in groups) ...[
                if (title.isNotEmpty) _CenteredSectionTitle(title),
                _CatGroup(cats: cats, onOpen: onOpen),
                const SizedBox(height: AppSpace.md),
              ],
              _CenteredSectionTitle(S.versione),
              NGroupedCard(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                dividerIndent: 48,
                children: [
                  NSettingsRow(
                    key: const ValueKey('settings-about-entry'),
                    icon: Icons.info_outline_rounded,
                    title: S.settingsLicenze,
                    subtitle: '${S.settingsComeFunziona} · ${S.extra2NovitaTitolo} · Privacy',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const _AboutPage(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.md),
              const _VersionFooterCard(),
              if (st.developerMode) ...[
                const SizedBox(height: AppSpace.lg),
                _CenteredSectionTitle(S.devSection),
                const SettingsDeveloperGroup(version: appVersion),
              ],
              const SizedBox(height: AppSpace.lg),
            ],
          );
        },
      ),
    );
  }
}

class _CenteredSectionTitle extends StatelessWidget {
  const _CenteredSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpace.xs, top: AppSpace.xxs),
    child: Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: AppType.label,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
          color: context.tokens.text3,
        ),
      ),
    ),
  );
}

/// N-Studio Pro entry card in Settings.
class _PremiumCard extends StatelessWidget {
  const _PremiumCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: PremiumService.I,
      builder: (context, _) {
        final pro = PremiumService.I.isPro;
        return Container(
          key: const ValueKey('settings-premium'),
          decoration: BoxDecoration(
            color: t.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.card),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PremiumScreen()),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.lg),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: t.accentRed.withValues(alpha: 0.18),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        pro
                            ? Icons.verified_rounded
                            : Icons.workspace_premium_rounded,
                        color: t.accentRed,
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  S.proTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppType.bodyLarge,
                                    fontWeight: FontWeight.w600,
                                    color: t.text,
                                  ),
                                ),
                              ),
                              const SizedBox(width: AppSpace.sm),
                              const ProBadge(),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            pro ? S.proSettingsSubActive : S.proSettingsSub,
                            style: TextStyle(
                              fontSize: AppType.label,
                              color: t.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: t.accentRed),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Gentle backup reminder after many changes: "Make a backup" or "Later".
class _BackupCard extends StatelessWidget {
  const _BackupCard();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    final t = context.tokens;
    return Container(
      key: const ValueKey('settings-backup-reminder'),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.save_alt_rounded,
                size: 22,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: AppSpace.lg),
              Expanded(
                child: Text(
                  S.comodoBkPromemoria,
                  style: TextStyle(
                    fontSize: AppType.bodyLarge,
                    color: context.tokens.text,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: st.snoozeBackupReminder,
                child: Text(S.comodoBkPiuTardi),
              ),
              const SizedBox(width: AppSpace.sm),
              NPrimaryButton(
                expand: false,
                onPressed: () => backupSave(context),
                label: S.comodoBkFai,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Compact two-line version footer matching the approved Settings layout.
/// Seven taps on the version unlock developer options.
class _VersionFooterCard extends StatelessWidget {
  const _VersionFooterCard();

  void _tapVersion(BuildContext context) {
    final st = AppState.I;
    if (st.tapVersionForDeveloper()) {
      showMsg(context, S.devUnlocked);
    } else if (!st.developerMode) {
      showMsg(context, S.devTapsLeft(st.devTapsLeft));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final name = PremiumService.I.isBetaBuild
        ? 'N-Studio Beta'
        : S.iconFormatter;
    final versionLine = S.versioneBreve(appVersion);
    return GestureDetector(
      key: const ValueKey('settings-version'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _tapVersion(context),
      child: Container(
        key: const ValueKey('settings-profile'),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.lg,
          vertical: AppSpace.md,
        ),
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        child: Column(
          children: [
            Text(
              '$name · $versionLine',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppType.body,
                fontWeight: FontWeight.w600,
                color: t.text,
              ),
            ),
            const SizedBox(height: AppSpace.xxs),
            Text(
              PremiumService.I.isGithubBuild
                  ? S.ux3bLicense
                  : 'Open-source · AGPL-3.0',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppType.caption,
                color: t.text3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dedicated About, Legal & Support subpage (centered title, zero borders).
class _AboutPage extends StatelessWidget {
  const _AboutPage();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Scaffold(
      backgroundColor: t.page,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                pageGutter(context),
                AppSpace.md,
                pageGutter(context),
                0,
              ),
              child: LargeHeader(
                S.versione,
                onBack: () => Navigator.of(context).maybePop(),
              ),
            ),
            Expanded(
              child: SettingsList(
                children: [
                  const _ProfileCard(),
                  const SizedBox(height: AppSpace.md),
                  const SettingsTourTile(),
                  const SizedBox(height: AppSpace.md),
                  NGroupedCard(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                    children: [
                      InkWell(
                        key: const ValueKey('settings-feature-guide'),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: () => showFeatureGuideSheet(context),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: kRowMinHeight),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.help_outline_outlined,
                                  size: 22,
                                  color: t.text2,
                                ),
                                const SizedBox(width: AppSpace.md),
                                Expanded(
                                  child: Text(
                                    S.settingsComeFunziona,
                                    style: UiText.rowTitle(context),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: t.text3,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (PremiumService.I.isGithubBuild) ...[
                    const SizedBox(height: AppSpace.md),
                    const _SupportCard(),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// App "profile": identity, version, active base and accent.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard();

  /// Seven taps on the version unlock developer options, with a toast of what is left.
  void _tapVersion(BuildContext context) {
    final st = AppState.I;
    if (st.tapVersionForDeveloper()) {
      showMsg(context, S.devUnlocked);
    } else if (!st.developerMode) {
      showMsg(context, S.devTapsLeft(st.devTapsLeft));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget actionRow({
      Key? key,
      required IconData icon,
      required String title,
      required VoidCallback onTap,
    }) => InkWell(
      key: key,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kRowMinHeight),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          child: Row(
            children: [
              NSettingsIconBox(icon),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  title,
                  style: UiText.rowTitle(context),
                ),
              ),
              Icon(Icons.chevron_right_outlined, size: 18, color: t.text3),
            ],
          ),
        ),
      ),
    );

    return Container(
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.asset(
                    PremiumService.I.isBetaBuild
                        ? 'assets/branding/app_icon_beta.png'
                        : 'assets/branding/app_icon.png',
                    width: 64,
                    height: 64,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                Text(
                  PremiumService.I.isBetaBuild
                      ? 'N-Studio Beta'
                      : S.iconFormatter,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppType.title,
                    fontWeight: FontWeight.w700,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: AppSpace.xxs),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _tapVersion(context),
                  child: Text(
                    PremiumService.I.isBetaBuild
                        ? '${S.versioneBreve(appVersion)} · Beta'
                        : S.versioneBreve(appVersion),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: t.text2,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Divider(height: 1, color: t.text3.withValues(alpha: 0.16)),
                const SizedBox(height: AppSpace.md),
                Text(
                  PremiumService.I.isGithubBuild
                      ? S.ux3bDisclaimer
                      : S.settingsDisclaimerIndipendente,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppType.label,
                    height: 1.4,
                    color: t.text2,
                  ),
                ),
                if (PremiumService.I.isGithubBuild) ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    S.ux3bLicense,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: t.text3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: t.text3.withValues(alpha: 0.16)),
          actionRow(
            key: const ValueKey('settings-whats-new'),
            icon: Icons.new_releases_outlined,
            title: S.extra2NovitaTitolo,
            onTap: () => showWhatsNew(context),
          ),
          Divider(
            height: 1,
            indent: AppSpace.lg,
            endIndent: AppSpace.lg,
            color: t.text3.withValues(alpha: 0.12),
          ),
          actionRow(
            key: const ValueKey('settings-privacy-policy'),
            icon: Icons.privacy_tip_outlined,
            title: S.settingsPrivacyPolicy,
            onTap: () => showLegalDocument(context, isTerms: false),
          ),
          Divider(
            height: 1,
            indent: AppSpace.lg,
            endIndent: AppSpace.lg,
            color: t.text3.withValues(alpha: 0.12),
          ),
          actionRow(
            key: const ValueKey('settings-terms'),
            icon: Icons.description_outlined,
            title: S.settingsTermini,
            onTap: () => showLegalDocument(context, isTerms: true),
          ),
          Divider(
            height: 1,
            indent: AppSpace.lg,
            endIndent: AppSpace.lg,
            color: t.text3.withValues(alpha: 0.12),
          ),
          if (PremiumService.I.isGithubBuild) ...[
            actionRow(
              icon: Icons.code_rounded,
              title: S.ux3bSource,
              onTap: () => launchUrl(
                Uri.parse(kRepoUrl),
                mode: LaunchMode.externalApplication,
              ),
            ),
            Divider(
              height: 1,
              indent: AppSpace.lg,
              endIndent: AppSpace.lg,
              color: t.text3.withValues(alpha: 0.12),
            ),
          ],
          actionRow(
            key: const ValueKey('settings-closed-beta'),
            icon: Icons.bug_report_outlined,
            title: S.settingsClosedBeta,
            onTap: () => launchUrl(
              Uri.parse('$kRepoUrl/issues'),
              mode: LaunchMode.externalApplication,
            ),
          ),
          Divider(
            height: 1,
            indent: AppSpace.lg,
            endIndent: AppSpace.lg,
            color: t.text3.withValues(alpha: 0.12),
          ),
          actionRow(
            key: const ValueKey('settings-copy-diag'),
            icon: Icons.copy_all_outlined,
            title: S.settingsCopiaDiag,
            onTap: () async {
              final report =
                  'N-Studio $appVersion · core ${coreVersion()} · ${Platform.operatingSystem}';
              await Clipboard.setData(ClipboardData(text: report));
              if (!context.mounted) return;
              showMsg(context, S.settingsDiagCopiato);
            },
          ),
          Divider(
            height: 1,
            indent: AppSpace.lg,
            endIndent: AppSpace.lg,
            color: t.text3.withValues(alpha: 0.12),
          ),
          actionRow(
            key: const ValueKey('settings-licenses'),
            icon: Icons.article_outlined,
            title: S.settingsLicenze,
            onTap: () => showLicensePage(
              context: context,
              applicationName: PremiumService.I.isBetaBuild
                  ? 'N-Studio Beta'
                  : 'N-Studio',
              applicationVersion: appVersion,
            ),
          ),
        ],
      ),
    );
  }
}

/// Source code repository (AGPL-3.0-only).
const kRepoUrl = 'https://github.com/ImSteazyyy/icon-formatter';

/// Page where people can support the project (everything in the app is free).
const kKofiUrl = 'https://ko-fi.com/imsteazyy';

/// "Support the project": opens the Ko-fi page.
class _SupportCard extends StatelessWidget {
  const _SupportCard();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const ValueKey('settings-support'),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kRowMinHeight),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () => launchUrl(
            Uri.parse(kKofiUrl),
            mode: LaunchMode.externalApplication,
          ),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Row(
              children: [
                Icon(
                  Icons.favorite_rounded,
                  size: 26,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.sostieniTitolo,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: context.tokens.text,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        S.sostieniSub,
                        style: TextStyle(
                          fontSize: AppType.body,
                          color: context.tokens.text2,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.open_in_new_rounded,
                  size: 18,
                  color: context.tokens.text3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AiEnhancerSettingsCard extends StatelessWidget {
  const _AiEnhancerSettingsCard();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    final t = context.tokens;
    final sharpen = st.look.sharpen;
    final level = sharpen <= 0.01
        ? 0
        : sharpen <= 0.45
            ? 1
            : 2;
    return Column(
      key: const ValueKey('settings-ai-enhancer'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 20, color: t.text),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  S.aiEnhancerTitolo,
                  style: TextStyle(
                    fontSize: AppType.bodyLarge,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(Icons.info_outline_rounded, size: 18, color: t.text2),
                tooltip: S.aiEnhancerSezione,
                onPressed: () => showMsg(context, S.aiEnhancerInfo),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          NSegmented<int>(
            segments: [
              NSegment(0, S.aiEnhancerSpento),
              NSegment(1, S.aiEnhancerNaturale),
              NSegment(2, S.aiEnhancerNitido),
            ],
            selected: level,
            onChanged: (v) {
              final val = v == 0 ? 0.0 : (v == 1 ? 0.30 : 0.65);
              st.update(() => st.look.sharpen = val);
            },
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            switch (level) {
              0 => S.aiEnhancerSpentoSub,
              1 => S.aiEnhancerNaturaleSub,
              _ => S.aiEnhancerNitidoSub,
            },
            style: TextStyle(fontSize: AppType.label, color: t.text2),
          ),
          const SizedBox(height: AppSpace.md),
          const AiEnhancerComparePreview(compact: true),
          const SizedBox(height: AppSpace.sm),
          NToggleTile(
            title: S.aiEnhancerBassaRis,
            subtitle: S.aiEnhancerBassaRisSub,
            wrap: true,
            value: sharpen > 0.01,
            onChanged: (v) => st.update(() => st.look.sharpen = v ? 0.30 : 0.0),
          ),
          NToggleTile(
            title: S.aiEnhancerTrattiSottili,
            subtitle: S.aiEnhancerTrattiSottiliSub,
            wrap: true,
            value: sharpen >= 0.45,
            onChanged: (v) => st.update(() => st.look.sharpen = v ? 0.65 : 0.30),
          ),
          NToggleTile(
            title: S.aiEnhancerPreservaProp,
            subtitle: S.aiEnhancerPreservaPropSub,
            wrap: true,
            value: st.lucent.keepComposition,
            onChanged: (v) => st.update(() => st.lucent.keepComposition = v),
          ),
          const SizedBox(height: AppSpace.xs),
          Divider(
            height: 1,
            color: t.text3.withValues(alpha: 0.14),
          ),
          InkWell(
            key: const ValueKey('settings-ai-small'),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: () async {
              final ctrl = PackBuilderController.I;
              if (ctrl.busy) return;
              final n = await ctrl.enhanceLowResOriginals();
              if (context.mounted) {
                showMsg(
                  context,
                  n == 0
                      ? S.settingsAiLowResNone
                      : S.settingsAiLowResDone(n),
                );
              }
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kRowMinHeight),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 0,
                  vertical: AppSpace.sm,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t.control,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Icon(
                        Icons.auto_fix_high_outlined,
                        size: 20,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.settingsAiSmallTitle,
                            softWrap: true,
                            style: TextStyle(
                              fontSize: AppType.body,
                              fontWeight: FontWeight.w600,
                              color: t.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            S.settingsAiSmallSub,
                            softWrap: true,
                            style: TextStyle(
                              fontSize: AppType.label,
                              color: t.text2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: t.text3),
                  ],
                ),
              ),
            ),
          ),
        ],
    );
  }
}

/// One group of categories: clean borderless stacked rows (no empty tall 2-col cards).
class _CatGroup extends StatelessWidget {
  const _CatGroup({required this.cats, required this.onOpen});

  final List<SettingsCat> cats;
  final ValueChanged<SettingsCat> onOpen;

  @override
  Widget build(BuildContext context) {
    return NGroupedCard(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      dividerIndent: 48,
      children: [
        for (final cat in cats)
          NSettingsRow(
            key: ValueKey('cat-${cat.name}'),
            icon: cat.icon,
            title: cat.label,
            subtitle: cat.subtitle,
            onTap: () => onOpen(cat),
          ),
      ],
    );
  }
}

/// Category page: round back button + large title, then the page body.
class _CatPage extends StatelessWidget {
  const _CatPage({required this.cat});

  final SettingsCat cat;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              pageGutter(context),
              AppSpace.md,
              pageGutter(context),
              0,
            ),
            child: LargeHeader(
              cat.label,
              onBack: () => Navigator.of(context).maybePop(),
            ),
          ),
          Expanded(child: _Page(cat: cat)),
        ],
      ),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page({required this.cat});

  final SettingsCat cat;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      // Pages are created fresh on every change (not const): they read
      // AppState directly in build, so a const instance would never redraw.
      builder: (context, _) => switch (cat) {
        SettingsCat.appearance => _AppearancePage(),
        SettingsCat.processing => _ProcessingPage(
          onOpenPack: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(
                body: SafeArea(child: _PackPage()),
              ),
            ),
          ),
        ),
        SettingsCat.bases => SingleChildScrollView(
          padding: dockPadding(context),
          child: BasesScreen(embedded: true),
        ),
        SettingsCat.pack => _PackPage(),
        SettingsCat.export => _ExportPage(),
        SettingsCat.system => _SystemPage(),
      },
    );
  }
}

/// The bottom pill at the size being chosen, on a small card. It only shows: it
/// takes no taps and is hidden from screen readers (the slider says the size).
class _NavSizePreview extends StatelessWidget {
  const _NavSizePreview();

  static const _icons = [
    Icons.home_outlined,
    Icons.search_rounded,
    Icons.grid_view_rounded,
    Icons.tune_rounded,
    Icons.settings_outlined,
  ];

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ValueListenableBuilder<double>(
      valueListenable: NavMetrics.chosen,
      builder: (context, scale, _) => Container(
        key: const ValueKey('settings-nav-preview'),
        height: 112,
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, c) => Center(
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: NavPill(
                  index: 0,
                  icons: _icons,
                  labels: List.filled(_icons.length, S.navAnteprima),
                  onTap: (_) {},
                  animate: AppState.I.appearance.animations,
                  metrics: NavMetrics(scale),
                  maxWidth: c.maxWidth,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AppearancePage extends StatelessWidget {
  const _AppearancePage();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    final a = st.appearance;
    return SettingsList(
      children: [
        // follow the phone, or light / dark; the new look spreads from the choice
        SectionTitle(S.comodoTema),
        NSegmented<ThemeChoice>(
          segments: [
            NSegment(ThemeChoice.system, S.comodoTemaSistema),
            NSegment(ThemeChoice.light, S.comodoTemaChiaro),
            NSegment(ThemeChoice.dark, S.comodoTemaScuro),
          ],
          selected: a.themeChoice,
          onChanged: (v) => ThemeReveal.run(
            () => st.update(() {
              a.themeChoice = v;
              a.syncLight();
            }),
          ),
        ),
        SectionTitle(S.navLayoutTitolo),
        NSegmented<bool>(
          key: const ValueKey('settings-nav-layout'),
          segments: [
            NSegment(false, S.navLayout3),
            NSegment(true, S.navLayout5),
          ],
          selected: a.navLayout5Tabs,
          onChanged: (v) => st.update(() => a.navLayout5Tabs = v),
        ),
        SectionTitle(S.interfaccia),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          dividerIndent: 48,
          children: [
            NSettingsRow(
              key: const ValueKey('settings-language'),
              icon: Icons.language_rounded,
              title: S.lingua,
              subtitle: a.language.isEmpty
                  ? S.linguaSistema
                  : (appLanguages[a.language] ?? a.language),
              onTap: () async {
                final picked = await showMenuSheet<String>(
                  context,
                  title: S.lingua,
                  rows: (ctx) => [
                    MenuRow(
                      icon: Icons.language_rounded,
                      title: S.linguaSistema,
                      selected: a.language.isEmpty,
                      onTap: () => Navigator.pop(ctx, ''),
                    ),
                    for (final e in appLanguages.entries)
                      MenuRow(
                        icon: Icons.language_rounded,
                        title: e.value,
                        selected: a.language == e.key,
                        onTap: () => Navigator.pop(ctx, e.key),
                      ),
                  ],
                );
                if (picked != null) st.update(() => a.language = picked);
              },
            ),
          ],
        ),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          dividerIndent: 0,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: SliderRow(
                key: const ValueKey('settings-nav-size'),
                icon: Icons.height_rounded,
                label: S.navDimensione,
                subtitle: S.navDimensioneSub,
                defaultValue: kNavScaleDefault,
                value: a.navScale,
                min: kNavScaleMin,
                max: kNavScaleMax,
                divisions: 9,
                format: (v) => '${(v * 100).round()}%',
                onChanged: (v) {
                  if ((v * 100).round() != (a.navScale * 100).round()) {
                    Haptics.selection();
                  }
                  st.update(() => a.navScale = v);
                },
              ),
            ),
            const _NavSizePreview(),
          ],
        ),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          dividerIndent: 48,
          children: [
            // off while power saving is on: its value is put back when it goes off
            SettingSwitch(
              icon: Icons.animation_rounded,
              title: S.animazioni,
              subtitle: S.animazioniSub,
              value: a.animations,
              onChanged: a.powerSaving
                  ? null
                  : (v) => st.update(() => a.animations = v),
            ),
            SettingSwitch(
              icon: Icons.battery_saver_rounded,
              title: S.comodoRisparmio,
              subtitle: S.comodoRisparmioSub,
              value: a.powerSaving,
              onChanged: (v) => st.setPowerSaving(v),
            ),
            // optional looks, off by default; the glow also stops with power saving
            SettingSwitch(
              icon: Icons.grid_view_rounded,
              title: S.dotMatrixTitle,
              subtitle: S.dotMatrixSub,
              value: a.dotMatrix,
              onChanged: (v) => st.update(() => a.dotMatrix = v),
            ),
            SettingSwitch(
              icon: Icons.blur_on_rounded,
              title: S.glyphGlowTitle,
              subtitle: S.glyphGlowSub,
              value: a.glyphGlow,
              onChanged: (v) => st.update(() => a.glyphGlow = v),
            ),
            // follows the phone's touch feedback setting; off while power saving is on
            SettingSwitch(
              key: const ValueKey('settings-haptics'),
              icon: Icons.vibration_rounded,
              title: S.hapticsTitle,
              subtitle: a.powerSaving ? S.hapticsOffPowerSaving : S.hapticsSub,
              value: a.haptics,
              onChanged: a.powerSaving
                  ? null
                  : (v) => st.update(() => a.haptics = v),
            ),
          ],
        ),
      ],
    );
  }
}

/// Processing: workflow switches, the cut-out provider (the segmentation
/// controls live only in the Icon style sheet, linked from here) and the
/// engine details, collapsed by default.
class _ProcessingPage extends StatelessWidget {
  const _ProcessingPage({this.onOpenPack});

  final VoidCallback? onOpenPack;

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    return SettingsList(
      children: [
        SectionTitle(S.ux1a2Flusso),
        SettingSwitch(
          icon: Icons.dashboard_customize_outlined,
          title: S.autoMandaAlPack,
          subtitle: S.autoMandaAlPackSub,
          value: st.autoSendToPack,
          onChanged: (v) => st.update(() => st.autoSendToPack = v),
        ),
        SectionTitle(S.ux1a2Ritaglio),
        const _BgProviderBox(),
        // Full Local AI needs its model: a compact card shows it and downloads it
        if (st.bgProvider == BgProvider.localAi) ...[
          const SizedBox(height: AppSpace.sm),
          const LocalAiBox(compact: true),
        ],
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.aiEnhancerSezione),
        const _AiEnhancerSettingsCard(),
        const SizedBox(height: AppSpace.md),
        _LinkRow(
          key: const ValueKey('processing-fine-tune'),
          icon: Icons.tune_rounded,
          title: S.ux1a2RegolaStile,
          subtitle: S.ux1a2RegolaStileSub,
          // the sheet lives in Studio: switching there is the link
          onTap: () => requestedTab.value = 'studio',
        ),
        const SizedBox(height: AppSpace.lg),
        // engine details (model list, thresholds, margins): developer mode only
        if (st.developerMode)
          _Collapsible(
            key: const ValueKey('processing-advanced'),
            title: S.ux1a2Avanzate,
            subtitle: S.ux1a2AvanzateSub,
            children: [
              const LocalAiBox(),
              const SizedBox(height: AppSpace.lg),
              SectionTitle(S.scalaPosizionePredefinite),
              SliderRow(
                label: S.posizioneX,
                subtitle: S.posizioneXSub,
                defaultValue: 0,
                value: st.offsetX,
                min: -0.15,
                max: 0.15,
                format: (v) => (v * 100).toStringAsFixed(1),
                onChanged: (v) => st.update(() => st.offsetX = v),
              ),
              SliderRow(
                label: S.posizioneY,
                subtitle: S.posizioneYSub,
                defaultValue: 0,
                value: st.offsetY,
                min: -0.15,
                max: 0.15,
                format: (v) => (v * 100).toStringAsFixed(1),
                onChanged: (v) => st.update(() => st.offsetY = v),
              ),
              Text(
                S.marginiDerivanoDallaCalibrazioneDel,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: context.tokens.text3,
                ),
              ),
              const SizedBox(height: AppSpace.sm),
            ],
          ),
        if (onOpenPack != null) ...[
          const SizedBox(height: AppSpace.md),
          _LinkRow(
            icon: Icons.auto_awesome_mosaic_outlined,
            title: S.pack,
            subtitle: S.ux1a2AvanzateSub,
            onTap: onOpenPack!,
          ),
        ],
      ],
    );
  }
}

/// A row that opens another section (its chevron says so).
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => NSettingsRow(
    icon: icon,
    title: title,
    subtitle: subtitle,
    onTap: onTap,
  );
}

/// Collapsed by default: the header row opens the body under it.
class _Collapsible extends StatefulWidget {
  const _Collapsible({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  State<_Collapsible> createState() => _CollapsibleState();
}

class _CollapsibleState extends State<_Collapsible> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kRowMinHeight),
        child: InkWell(
          key: const ValueKey('collapsible-header'),
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(
                          fontSize: AppType.body,
                          fontWeight: FontWeight.w500,
                          color: context.tokens.text,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        widget.subtitle,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: context.tokens.text2,
                        ),
                      ),
                    ],
                  ),
                ),
                AnimatedRotation(
                  turns: _open ? 0.5 : 0,
                  duration: AppMotion.medium,
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: context.tokens.text3,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      if (_open) ...widget.children,
    ],
  );
}

class _PackPage extends StatelessWidget {
  const _PackPage();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    final s = st.packSegment;
    final current = st.presets.where((p) => p.id == st.packPresetId).firstOrNull;
    return SettingsList(
      children: [
        SectionTitle(S.segmentazionePackCleanup),
        // four long labels do not fit four segments, so the choice is a sheet
        MenuRow(
          key: const ValueKey('pack-seg-mode'),
          icon: Icons.auto_fix_high_rounded,
          title: segModeLabel(s.mode),
          subtitle: S.segModeSub,
          onTap: () async {
            final m = await showMenuSheet<SegMode>(
              context,
              title: S.segmentazionePackCleanup,
              rows: (ctx) => [
                for (final m in SegMode.values)
                  MenuRow(
                    icon: Icons.auto_fix_high_rounded,
                    title: segModeLabel(m),
                    selected: m == s.mode,
                    onTap: () => Navigator.pop(ctx, m),
                  ),
              ],
            );
            if (m != null) {
              st.update(() => st.packSegment = copySegment(s, mode: m));
            }
          },
        ),
        SliderRow(
          label: S.sensibilita,
          subtitle: S.sensibilitaSub,
          defaultValue: st.defaultSegment.tolerance,
          value: s.tolerance,
          min: 0.03,
          max: 0.3,
          format: (v) => v.toStringAsFixed(2),
          onChanged: (v) =>
              st.update(() => st.packSegment = copySegment(s, tolerance: v)),
        ),
        NToggleTile(
          title: S.rimuoviSfondoRacchiuso,
          subtitle: S.rimuoviSfondoRacchiusoSub,
          value: s.removeHoles,
          onChanged: (v) =>
              st.update(() => st.packSegment = copySegment(s, removeHoles: v)),
        ),
        NToggleTile(
          title: S.rifinisciBordi,
          subtitle: S.rifinisciBordiSub,
          value: s.refineEdges,
          onChanged: (v) =>
              st.update(() => st.packSegment = copySegment(s, refineEdges: v)),
        ),
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.stileDestinazione),
        NSegmented<StudioMode>(
          segments: [
            NSegment(StudioMode.original, S.stileOriginale),
            NSegment(StudioMode.translucent, S.traslucido),
            NSegment(StudioMode.preset, S.preset),
          ],
          selected: st.packMode,
          onChanged: (v) => st.update(() => st.packMode = v),
        ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.sm),
          child: Text(
            S.stileDestinazioneSub,
            style: TextStyle(
              fontSize: AppType.label,
              color: context.tokens.text2,
            ),
          ),
        ),
        const SizedBox(height: AppSpace.md),
        // the preset list can grow, so the choice is a sheet, not a dropdown
        MenuRow(
          key: const ValueKey('pack-preset'),
          icon: Icons.palette_outlined,
          title: S.presetModalitaPreset,
          subtitle: current == null ? null : presetDisplayName(current),
          onTap: () async {
            final id = await showMenuSheet<String>(
              context,
              title: S.presetModalitaPreset,
              rows: (ctx) => [
                for (final p in st.presets)
                  MenuRow(
                    icon: Icons.palette_outlined,
                    title: presetDisplayName(p),
                    selected: p.id == st.packPresetId,
                    onTap: () => Navigator.pop(ctx, p.id),
                  ),
              ],
            );
            if (id != null) st.update(() => st.packPresetId = id);
          },
        ),
        const SizedBox(height: AppSpace.md),
        Text(
          S.risultatiAmbiguiGlyphSimileAllo,
          style: TextStyle(
            fontSize: AppType.label,
            color: context.tokens.text2,
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.consSezione),
        NToggleTile(
          key: const ValueKey('settings-consistency-manual'),
          title: S.consManuale,
          subtitle: S.consManualeSub,
          value: st.consistencyManualEnabled,
          onChanged: (v) => st.update(() => st.consistencyManualEnabled = v),
        ),
        NToggleTile(
          key: const ValueKey('settings-consistency-post-import'),
          title: S.consDopoImport,
          subtitle: S.consDopoImportSub,
          value: st.consistencyAfterImportEnabled,
          onChanged: (v) =>
              st.update(() => st.consistencyAfterImportEnabled = v),
        ),
        NToggleTile(
          key: const ValueKey('settings-consistency-periodic'),
          title: S.consPeriodico,
          subtitle: S.consPeriodicoSub,
          value: st.consistencyPeriodicEnabled,
          onChanged: (v) =>
              st.update(() => st.consistencyPeriodicEnabled = v),
        ),
        if (st.consistencyPeriodicEnabled) ...[
          const SizedBox(height: AppSpace.sm),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: Text(
              S.consCadenza,
              style: TextStyle(
                fontSize: AppType.label,
                color: context.tokens.text2,
              ),
            ),
          ),
          NSegmented<int>(
            key: const ValueKey('settings-consistency-interval'),
            segments: [
              NSegment(12, S.consOre12),
              NSegment(24, S.consOre24),
              NSegment(168, S.consGiorni7),
            ],
            selected: st.consistencyPeriodicHours,
            onChanged: (v) => st.update(() => st.consistencyPeriodicHours = v),
          ),
        ],
        const SizedBox(height: AppSpace.lg),
        Container(
          key: const ValueKey('settings-theme-bg-note'),
          padding: const EdgeInsets.all(AppSpace.md),
          decoration: BoxDecoration(
            color: context.tokens.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.contrast_rounded,
                size: 18,
                color: context.tokens.text2,
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.temaIconeBgNotaTitolo,
                      style: TextStyle(
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w600,
                        color: context.tokens.text,
                      ),
                    ),
                    const SizedBox(height: AppSpace.xxs),
                    Text(
                      S.temaIconeBgNotaSub,
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: context.tokens.text2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        MenuRow(
          key: const ValueKey('settings-reset-pack'),
          icon: Icons.delete_sweep_outlined,
          title: S.pbResetPack,
          subtitle: S.pbResetPackSub,
          destructive: true,
          onTap: () async {
            if (await confirm(
              context,
              S.pbResetPackTitle,
              S.pbResetPackBody,
              ok: S.elimina,
              destructive: true,
            )) {
              await PackBuilderController.I.resetPack();
              if (context.mounted) showMsg(context, S.pbResetPackDone);
            }
          },
        ),
      ],
    );
  }
}

class _ExportPage extends StatelessWidget {
  const _ExportPage();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    final ex = st.export;
    return SettingsList(
      children: [
        SectionTitle(S.packPersonalizzato),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: 6,
          ),
          dividerIndent: 0,
          children: [
            NSettingsRow(
              icon: Icons.badge_outlined,
              key: const ValueKey('pack-name'),
              title: S.packNome,
              subtitle: ex.packName.trim().isEmpty
                  ? 'N-Studio Pack'
                  : ex.packName.trim(),
              onTap: () async {
                if (!context.mounted) return;
                final n = await askText(
                  context,
                  S.packNome,
                  initial: ex.packName,
                );
                if (n != null) st.update(() => ex.packName = n.trim());
              },
            ),
          ],
        ),
        SectionTitle(S.formato),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: 6,
          ),
          dividerIndent: 0,
          children: [
            NSettingsRow(
              icon: Icons.image_outlined,
              title: 'PNG',
              subtitle: S.pngRgbaTrasparenzaReale8,
            ),
          ],
        ),
        SectionTitle(S.nomiFile),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: 6,
          ),
          dividerIndent: 0,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  NSegmented<ExportNaming>(
                    segments: [
                      NSegment(ExportNaming.original, S.nomeOriginale),
                      NSegment(ExportNaming.withSize, S.nomeDimensione),
                      NSegment(ExportNaming.prefixed, S.prefissoNome),
                    ],
                    selected: ex.naming,
                    onChanged: (v) => st.update(() => ex.naming = v),
                  ),
                  if (ex.naming == ExportNaming.prefixed)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.sm),
                      child: TextFormField(
                        initialValue: ex.prefix,
                        decoration: InputDecoration(labelText: S.prefisso),
                        onChanged: (v) => st.update(() => ex.prefix = v),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xs,
                      AppSpace.sm,
                      AppSpace.xs,
                      0,
                    ),
                    child: Text(
                      S.esempio(ex.fileName('calendar', st.translucentSize)),
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: context.tokens.text2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        SectionTitle(S.destinazione),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: 6,
          ),
          dividerIndent: 0,
          children: [
            NSettingsRow(
              icon: Icons.folder_outlined,
              title: ex.destination ?? S.sceltaOgniEsportazione,
              subtitle: S.androidDestinationHint,
            ),
          ],
        ),
      ],
    );
  }
}

/// Picks a .nip project and imports it (merge or replace is asked first). A renamed .zip
/// with a valid manifest is accepted too: the import checks the content, not the name.
Future<void> projectOpenPick(BuildContext context) async {
  if (!await requirePremium(context, feature: ProFeature.nipProjects) ||
      !context.mounted) {
    return;
  }
  final r = await FilePicker.platform.pickFiles(
    type: FileType.custom,
    allowedExtensions: [kNipExtension, 'zip'],
  );
  final path = r?.files.firstOrNull?.path;
  if (path == null || !context.mounted) return;
  await openProjectFlow(context, path);
}

/// Saves the backup file (shared by System and the reminder card); a saved file resets the reminder.
Future<void> backupSave(BuildContext context) async {
  final bytes = Uint8List.fromList(utf8.encode(AppState.I.backupJson()));
  final path = await FilePicker.platform.saveFile(
    fileName: 'icon-formatter-backup.json',
    bytes: bytes,
    type: FileType.custom,
    allowedExtensions: ['json'],
  );
  if (path == null) return;
  AppState.I.markBackupMade();
  if (context.mounted) showMsg(context, S.bkSalvato);
}

class _SystemPage extends StatefulWidget {
  const _SystemPage();

  @override
  State<_SystemPage> createState() => _SystemPageState();
}

class _SystemPageState extends State<_SystemPage> {
  String? _shizuku;
  bool _checkingShizuku = false;
  int? cache;
  int? outputs;
  int? cutouts;

  @override
  void initState() {
    super.initState();
    _refresh();
    if (Platform.isAndroid) _checkShizuku();
  }

  Future<void> _checkShizuku({bool request = false}) async {
    if (_checkingShizuku) return;
    setState(() => _checkingShizuku = true);
    try {
      if (request) await PlatformService.shizukuRequest();
      final state = await PlatformService.shizukuState();
      if (mounted) setState(() => _shizuku = state);
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => _checkingShizuku = false);
    }
  }

  Widget _shizukuCard() => NGroupedCard(
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
    dividerIndent: 48,
    children: [
      NSettingsRow(
        icon: Icons.security_rounded,
        title: S.setupShizuku,
        subtitle: switch (_shizuku) {
          'granted' => S.dpShizukuOk,
          'denied' => S.dpShizukuPermesso,
          'stopped' => S.dpShizukuNonAttivo,
          'old' => S.dpShizukuVecchioBreve,
          'missing' => S.dpShizukuNonInstallato,
          _ => S.asMai,
        },
        trailing: IconButton(
          tooltip: S.asControllaOra,
          onPressed: _checkingShizuku ? null : _checkShizuku,
          icon: const Icon(Icons.refresh_rounded),
        ),
      ),
      if (_shizuku == 'denied')
        NSettingsRow(
          title: S.dpConcedi,
          onTap: _checkingShizuku ? null : () => _checkShizuku(request: true),
        ),
      if (_shizuku == 'stopped')
        NSettingsRow(
          title: S.dpApriShizuku,
          onTap: () async {
            try {
              await PlatformService.openShizuku();
            } catch (e) {
              if (mounted) showErr(context, e);
            }
          },
        ),
    ],
  );

  Future<void> _backupRestore() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    final f = r?.files.firstOrNull;
    if (f == null) return;
    try {
      final data = f.bytes ?? await File(f.path!).readAsBytes();
      await AppState.I.restoreBackup(utf8.decode(data));
      if (mounted) showMsg(context, S.bkRipristinato);
    } on FormatException {
      if (mounted) showMsg(context, S.bkNonValido, error: true);
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _refresh() async {
    final c = await AppPaths.I.cacheSize();
    final o = await AppPaths.I.outputsSize();
    final k = (await cutoutCacheSize(dir: AppPaths.I.cutouts)).toInt();
    if (mounted) {
      setState(() {
        cache = c;
        outputs = o;
        cutouts = k;
      });
    }
  }

  /// Id of the cache being emptied: its button shows a spinner inline, the page stays usable.
  String? _busy;

  /// Empties one cache. Disabled when there is nothing to clear; the outputs
  /// (results of past sessions) ask for confirmation first.
  Widget _clearButton(
    String id,
    int? size,
    Future<void> Function() clear, {
    required String confirmTitle,
    required String confirmBody,
  }) {
    if (_busy == id) {
      return const SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(56, 36),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
          textStyle: const TextStyle(
            fontSize: AppType.label,
            fontWeight: FontWeight.w600,
          ),
        ),
        onPressed: size == null || size == 0
            ? null
            : () async {
                if (!await confirm(
                  context,
                  confirmTitle,
                  confirmBody,
                  ok: S.elimina,
                  destructive: true,
                ))
                  return;
                setState(() => _busy = id);
                try {
                  await clear();
                } finally {
                  if (mounted) setState(() => _busy = null);
                }
                await _refresh();
              },
        child: Text(S.svuota),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsList(
      children: [
        if (Platform.isAndroid) _shizukuCard(),
        SectionTitle(S.bkTitolo),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          dividerIndent: 48,
          children: [
            NSettingsRow(
              key: const ValueKey('backup-save'),
              icon: Icons.save_alt_rounded,
              title: S.bkSalva,
              subtitle: S.bkSalvaSub,
              onTap: () => backupSave(context),
            ),
            NSettingsRow(
              key: const ValueKey('backup-restore'),
              icon: Icons.settings_backup_restore_rounded,
              title: S.bkRipristina,
              subtitle: S.bkRipristinaSub,
              onTap: _backupRestore,
            ),
            NSettingsRow(
              key: const ValueKey('backup-project-nip'),
              icon: Icons.inventory_2_outlined,
              title: S.nipSheetTitolo,
              subtitle: S.nipSaveSub,
              onTap: () => showNipProjectSheet(
                context,
                onSaveStudio: () => saveProjectFlow(context),
                onOpenProject: () => projectOpenPick(context),
              ),
            ),
            const SettingsAutoBackupTile(),
            const SettingsWatchFolderTile(),
          ],
        ),
        SectionTitle(S.cache),
        NGroupedCard(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: 6,
          ),
          dividerIndent: 0,
          children: [
            NSettingsRow(
              title: S.fileTemporaneiImportZipEstratti,
              subtitle: cache == null ? '…' : formatBytes(cache!),
              trailing: _clearButton(
                'cache',
                cache,
                () => AppPaths.I.clearCache(),
                confirmTitle: S.eliminare(S.cache),
                confirmBody: S.fileOriginaliNonVengonoToccati,
              ),
            ),
            NSettingsRow(
              title: S.ux3cCutoutTitle,
              subtitle:
                  '${cutouts == null ? '…' : cutouts == 0 ? S.ux1a2RitagliVuoto : formatBytes(cutouts!)} · ${S.ux3cCutoutSub}',
              trailing: _clearButton(
                'cutouts',
                cutouts,
                () => cutoutCacheClear(dir: AppPaths.I.cutouts),
                confirmTitle: S.eliminare(S.ux3cCutoutTitle),
                confirmBody: S.fileOriginaliNonVengonoToccati,
              ),
            ),
            NSettingsRow(
              title: S.risultatiDelleSessioni,
              subtitle: outputs == null ? '…' : formatBytes(outputs!),
              trailing: _clearButton(
                'outputs',
                outputs,
                () => AppPaths.I.clearOutputs(),
                confirmTitle: S.eliminareRisultatiInterni,
                confirmBody: S.esportazioniGiaSalvateAltroveNon,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.performance),
        Text(
          AppState.I.threads == 0
              ? S.elaborazioneParallelaAuto
              : S.coreRustElaborazioneParallelaRayon(AppState.I.threads),
          style: TextStyle(
            fontSize: AppType.label,
            color: context.tokens.text2,
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.ripristino),
        NSecondaryButton(
          onPressed: () async {
            if (await confirm(
              context,
              S.ripristinareImpostazioni,
              S.presetAspettoEdExportTornano,
              ok: S.ripristina,
              destructive: true,
            )) {
              await AppState.I.resetAll();
            }
          },
          label: S.ripristinaImpostazioniPredefinite,
        ),
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.versione),
        Text(
          S.iconFormatterCore(appVersion, coreVersion()),
          style: TextStyle(
            fontSize: AppType.label,
            color: context.tokens.text2,
          ),
        ),
        Text(
          S.datiApp(AppPaths.I.root.path),
          style: TextStyle(
            fontSize: AppType.caption,
            color: context.tokens.text3,
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        const SettingsUpdateSwitch(),
        SettingsDiagnosticsTile(version: appVersion),
      ],
    );
  }
}

/// Cut-out choice: Hybrid Smart (default) or Full Local AI. Both run on the
/// phone; the model is downloaded from the compact card below Full Local AI.
class _BgProviderBox extends StatelessWidget {
  const _BgProviderBox();

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
            child: Text(
              S.providerRimozioneSfondo,
              style: TextStyle(
                fontSize: AppType.body,
                fontWeight: FontWeight.w600,
                color: context.tokens.text,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          NSegmented<BgProvider>(
            segments: [
              NSegment(BgProvider.local, S.scontornoClassico),
              NSegment(BgProvider.localAi, S.scontornoAiLocale),
            ],
            selected: st.bgProvider,
            onChanged: (v) => st.update(() => st.bgProvider = v),
          ),
          const SizedBox(height: AppSpace.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
            child: Text(
              st.bgProvider == BgProvider.localAi
                  ? S.scontornoAiSub
                  : S.scontornoIbridoSub,
              style: TextStyle(
                fontSize: AppType.caption,
                color: context.tokens.text3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
