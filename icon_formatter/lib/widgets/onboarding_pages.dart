import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../l10n/strings.dart';
import '../services/platform_service.dart';
import '../widgets/common.dart';
import '../widgets/feature_guide_sheet.dart';
import '../widgets/legal_dialog.dart';
import 'n_components.dart';
import '../app/design_tokens.dart';

/// Le 4 slide visive dell'onboarding in stile Nothing OS.
enum OnboardingPage { cutoutRatio, aiEnhancer, launcherLucent, reviewAndPack }

/// Body of one tour page. Static pages are plain widgets, no blur or shaders.
class OnboardingPageBody extends StatelessWidget {
  const OnboardingPageBody({super.key, required this.page});

  final OnboardingPage page;

  // No const instances here: a const page would keep its old texts after the
  // language changes, because Flutter skips rebuilding identical widgets.
  @override
  Widget build(BuildContext context) => switch (page) {
    OnboardingPage.cutoutRatio => _SlidePage(
      icon: Icons.crop_free_rounded,
      title: S.tourSlide1Titolo,
      sub: S.tourSlide1Sub,
    ),
    OnboardingPage.aiEnhancer => const _AiEnhancerSlide(),
    OnboardingPage.launcherLucent => _SlidePage(
      icon: Icons.brightness_6_rounded,
      title: S.tourSlide3Titolo,
      sub: S.tourSlide3Sub,
    ),
    OnboardingPage.reviewAndPack => const _ApplyPage(),
  };
}

/// One tour page: the content is centred in the free height and scrolls
/// only when the screen is too short for it, so nothing overflows.
class _TourPage extends StatelessWidget {
  const _TourPage({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: pageGutter(context),
        vertical: AppSpace.sm,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight - 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ),
      ),
    ),
  );
}

/// The illustration area of a page: a soft card holding one drawing.
class _ArtCard extends StatelessWidget {
  const _ArtCard({required this.child, this.height = 160});

  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    alignment: Alignment.center,
    margin: const EdgeInsets.only(bottom: AppSpace.xl),
    decoration: BoxDecoration(
      color: Palette.card,
      borderRadius: BorderRadius.circular(AppRadius.xl),
    ),
    child: child,
  );
}

/// Header for onboarding slides: full wrapped title and description (no ellipsis).
class _SlideHeader extends StatelessWidget {
  const _SlideHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        title,
        maxLines: 2,
        softWrap: true,
        style: UiText.screenTitle(context),
      ),
      const SizedBox(height: AppSpace.sm),
      Text(
        subtitle,
        softWrap: true,
        style: TextStyle(
          fontSize: AppType.body,
          height: 1.4,
          color: Palette.text2,
        ),
      ),
    ],
  );
}

/// A plain slide: a drawing, a title and one line.
class _SlidePage extends StatelessWidget {
  const _SlidePage({
    required this.icon,
    required this.title,
    required this.sub,
  });

  final IconData icon;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) => _TourPage(
    children: [
      _ArtCard(child: Icon(icon, size: 64, color: Palette.text2)),
      _SlideHeader(title: title, subtitle: sub),
    ],
  );
}

/// Slide 2: AI Icon Enhancer con confronto visivo Prima / Dopo.
class _AiEnhancerSlide extends StatelessWidget {
  const _AiEnhancerSlide();

  @override
  Widget build(BuildContext context) => _TourPage(
    children: [
      const Padding(
        padding: EdgeInsets.only(bottom: AppSpace.xl),
        child: AiEnhancerComparePreview(),
      ),
      _SlideHeader(
        title: S.tourSlide2Titolo,
        subtitle: S.tourSlide2Sub,
      ),
    ],
  );
}

/// Slide 4: Revisione Rapida, Pack Parziali e permessi opzionali.
class _ApplyPage extends StatelessWidget {
  const _ApplyPage();

  @override
  Widget build(BuildContext context) => _TourPage(
    children: [
      _ArtCard(
        height: 128,
        child: Icon(
          Icons.style_outlined,
          size: 64,
          color: Palette.text2,
        ),
      ),
      _SlideHeader(
        title: S.tourSlide4Titolo,
        subtitle: S.tourSlide4Sub,
      ),
      if (Platform.isAndroid) ...[
        const SizedBox(height: AppSpace.lg),
        SectionTitle(S.tourOptionalPerms),
        const OnboardingPermissions(embedded: true),
      ],
    ],
  );
}

/// Optional permissions, read again when the app comes back to the foreground.
class OnboardingPermissions extends StatefulWidget {
  const OnboardingPermissions({super.key, this.embedded = false});

  /// Inside a slide: only the rows, without the page frame.
  final bool embedded;

  @override
  State<OnboardingPermissions> createState() => _OnboardingPermissionsState();
}

class _OnboardingPermissionsState extends State<OnboardingPermissions>
    with WidgetsBindingObserver {
  bool notif = false;
  String shizuku = 'missing';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isAndroid) _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final sync = await PlatformService.autoSyncStatus();
      final sh = await PlatformService.shizukuState();
      if (!mounted) return;
      setState(() {
        notif = sync['notifications'] == true;
        shizuku = sh;
      });
    } catch (_) {}
  }

  // Requests only the OS notification permission; AutoSync stays off until explicitly enabled.
  Future<void> _allowNotif() async {
    try {
      final granted = await PlatformService.requestNotificationPermission();
      if (mounted) setState(() => notif = granted);
      await _refresh();
    } catch (_) {}
  }

  String get _shizukuText => switch (shizuku) {
    'granted' => S.dpShizukuOk,
    'denied' => S.dpShizukuNegato,
    'stopped' => S.dpShizukuFermo,
    'old' => S.dpShizukuVecchio,
    _ => S.dpShizukuMancante,
  };

  Widget? get _shizukuAction => switch (shizuku) {
    'stopped' => NSecondaryButton(
      onPressed: () => PlatformService.openShizuku(),
      label: S.dpApriShizuku,
    ),
    'denied' => NSecondaryButton(
      onPressed: () async {
        await PlatformService.shizukuRequest();
        await _refresh();
      },
      label: S.dpConcedi,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final rows = SettingsCard(
      children: [
        _PermRow(
          icon: Icons.notifications_none_rounded,
          title: S.tourNotifiche,
          desc: S.tourNotificheSoloPermessoDesc,
          ok: notif,
          status: notif ? S.tourStatoConcesso : S.tourStatoNonConcesso,
          action: notif
              ? null
              : NSecondaryButton(
                  key: const ValueKey('tour-allow-notif'),
                  onPressed: _allowNotif,
                  label: S.tourConcedi,
                ),
        ),
        _PermRow(
          icon: Icons.system_update_alt_rounded,
          title: S.tourSorgenti,
          desc: S.tourSorgentiDesc,
          status: S.tourStatoInfo,
        ),
        _PermRow(
          icon: Icons.terminal_rounded,
          title: S.setupShizuku,
          desc: S.tourShizukuDesc,
          ok: shizuku == 'granted',
          status: _shizukuText,
          action: _shizukuAction,
        ),
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.md),
          child: Builder(
            builder: (ctx) => Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpace.sm,
              runSpacing: AppSpace.xs,
              children: [
                NSecondaryButton(
                  onPressed: () => showLegalDocument(ctx, isTerms: false),
                  label: S.settingsPrivacyPolicy,
                ),
                NSecondaryButton(
                  onPressed: () => showLegalDocument(ctx, isTerms: true),
                  label: S.settingsTermini,
                ),
              ],
            ),
          ),
        ),
      ],
    );
    if (widget.embedded) return rows;
    return _TourPage(
      children: [
        _ArtCard(
          height: 140,
          child: Icon(
            Icons.verified_user_outlined,
            size: 64,
            color: Palette.text2,
          ),
        ),
        LargeHeader(S.tourPermessi, subtitle: S.tourPermSub),
        rows,
      ],
    );
  }
}

class _PermRow extends StatelessWidget {
  const _PermRow({
    required this.icon,
    required this.title,
    required this.desc,
    required this.status,
    this.ok = false,
    this.action,
  });

  final IconData icon;
  final String title;
  final String desc;
  final String status;
  final bool ok;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 22, color: Palette.text2),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: AppType.bodyLarge,
                  fontWeight: FontWeight.w600,
                  color: Palette.text,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          desc,
          style: TextStyle(
            fontSize: AppType.body,
            color: Palette.text2,
            height: 1.35,
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Row(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.info_outline_rounded,
              size: 16,
              color: ok ? Palette.ok : Palette.text3,
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                status,
                style: TextStyle(fontSize: AppType.body, color: Palette.text),
              ),
            ),
            ?action,
          ],
        ),
      ],
    ),
  );
}
