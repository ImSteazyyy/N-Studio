import 'package:flutter/material.dart';

import '../app/app_version.dart';
import '../app/design_tokens.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../widgets/n_components.dart';

/// After an app version change: shows the notes once. A fresh install only
/// records the version. Called once after the first frame.
void checkWhatsNew(BuildContext context, String version) {
  final st = AppState.I;
  if (st.lastSeenBuild == version) return;
  final fresh = st.lastSeenBuild.isEmpty;
  st.update(() => st.lastSeenBuild = version);
  if (!fresh) showWhatsNew(context);
}

/// Opens the dedicated full-screen editorial "What is new" showcase.
Future<void> showWhatsNew(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'whats-new'),
      builder: (_) => const WhatsNewScreen(),
    ),
  );
}

/// Dedicated full-screen editorial showcase in Nothing OS dark palette
/// (#000000 background, #141414 / #1C1C1E cards, #D71921 accents).
class WhatsNewScreen extends StatelessWidget {
  const WhatsNewScreen({super.key});

  static const _bg = Color(0xFF000000);
  static const _card = Color(0xFF141414);
  static const _cardRaised = Color(0xFF1C1C1E);
  static const _border = Color(0xFF262629);
  static const _red = Color(0xFFD71921);

  @override
  Widget build(BuildContext context) {
    final isIt = AppState.I.appearance.languageCode == 'it';
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Scaffold(
      key: const ValueKey('whats-new-screen'),
      backgroundColor: _bg,
      body: Stack(
        children: [
          // Subtle top-right Nothing red ambient glow
          Positioned(
            top: -80,
            right: -60,
            child: IgnorePointer(
              child: Container(
                width: 260,
                height: 260,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      _red.withValues(alpha: 0.22),
                      _red.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.sm,
                AppSpace.lg,
                AppSpace.xxl + bottom,
              ),
              children: [
                _TopBar(onBack: () => Navigator.of(context).pop()),
                const SizedBox(height: AppSpace.md),
                _HeroHeader(
                  version: kAppVersion,
                  title: S.extra2NovitaTitolo,
                  subtitle: isIt
                      ? 'Scontorno più pulito, sincronizzazione immediata con il pack e interfaccia rifinita in stile Nothing OS.'
                      : 'Cleaner icon cut-outs, instant Studio-to-Pack sync and a sharper Nothing OS interface.',
                ),
                const SizedBox(height: AppSpace.xl),
                _FeatureCard(
                  badge: isIt ? 'MOTORE & STUDIO' : 'ENGINE & STUDIO',
                  title: isIt
                      ? 'Scontorno Before / After più preciso'
                      : 'Sharper Before / After cut-outs',
                  description: isIt
                      ? 'Rimozione automatica dei piatti scuri arrotondati e anteprime fedeli anche sulle miniature e sui dettagli.'
                      : 'Automatic stripping of dark rounded plates with accurate previews across thumbnails and details.',
                  visual: const _BeforeAfterVisual(),
                ),
                const SizedBox(height: AppSpace.lg),
                _FeatureCard(
                  badge: isIt ? 'DOPPIO TEMA' : 'DUAL THEME',
                  title: isIt
                      ? 'Varianti Dark e Light sempre pronte'
                      : 'Dark & Light icon variants',
                  description: isIt
                      ? 'Genera e confronta in un attimo le varianti scura e chiara per adattare ogni icona al tuo launcher.'
                      : 'Generate and switch between Dark and Light icon variants to match your launcher setup.',
                  visual: const _DarkLightVisual(),
                ),
                const SizedBox(height: AppSpace.lg),
                _FeatureCard(
                  badge: isIt ? 'IMPORTAZIONE & SYNC' : 'IMPORT & SYNC',
                  title: isIt
                      ? 'Filtro app installate e sync sbloccato'
                      : 'Installed apps filter & instant sync',
                  description: isIt
                      ? 'Importa solo le icone delle app presenti sul telefono e trasferisci tutte le icone da Studio a Icons senza blocchi.'
                      : 'Import only icons for apps installed on your device and sync every Studio icon straight to your pack.',
                  visual: _ImportSyncVisual(isIt: isIt),
                ),
                const SizedBox(height: AppSpace.lg),
                _FeatureCard(
                  badge: isIt ? 'CONTROLLO PACK' : 'PACK CONTROL',
                  title: isIt
                      ? 'Icon Style in alto e Reset Pack'
                      : 'Header Icon Style & Pack Reset',
                  description: isIt
                      ? 'Accesso rapido allo stile dalla barra alta di Studio e reset completo del pack in Impostazioni per ripartire da zero.'
                      : 'Quick Icon Style access in the Studio header plus full pack reset in Settings to start fresh.',
                  visual: _ControlsVisual(isIt: isIt),
                ),
                const SizedBox(height: AppSpace.xl),
                _DoneButton(
                  label: isIt ? 'Inizia' : 'Continue',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        IconButton(
          key: const ValueKey('whats-new-back'),
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        ),
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md,
            vertical: AppSpace.xs,
          ),
          decoration: ShapeDecoration(
            color: WhatsNewScreen._cardRaised,
            shape: StadiumBorder(
              side: BorderSide(
                color: WhatsNewScreen._red.withValues(alpha: 0.45),
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: WhatsNewScreen._red,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              const Text(
                'N-STUDIO',
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroHeader extends StatelessWidget {
  const _HeroHeader({
    required this.version,
    required this.title,
    required this.subtitle,
  });

  final String version;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerRight,
              child: Opacity(
                opacity: 0.08,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Text(
                    version,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: AppType.display,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.5,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'v$version',
                  style: const TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                    color: WhatsNewScreen._red,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: AppType.display,
                    fontWeight: FontWeight.w700,
                    height: 1.05,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: AppType.bodyLarge,
                    height: 1.4,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    required this.badge,
    required this.title,
    required this.description,
    required this.visual,
  });

  final String badge;
  final String title;
  final String description;
  final Widget visual;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: WhatsNewScreen._card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: WhatsNewScreen._border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          visual,
          const SizedBox(height: AppSpace.lg),
          Text(
            badge,
            style: const TextStyle(
              fontSize: AppType.label,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: WhatsNewScreen._red,
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            title,
            style: const TextStyle(
              fontSize: AppType.title,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            description,
            style: TextStyle(
              fontSize: AppType.body,
              height: 1.4,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

class _BeforeAfterVisual extends StatelessWidget {
  const _BeforeAfterVisual();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: WhatsNewScreen._cardRaised,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          // Before: dark squircle with symbol
          Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: const Color(0xFF0A0A0C),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: const Color(0xFF2D2D32)),
                ),
                child: const Icon(
                  Icons.android_rounded,
                  size: 30,
                  color: Color(0xFF4CC9F0),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                'BEFORE',
                style: TextStyle(
                  fontSize: AppType.label,
                  color: Colors.white.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
          Container(
            width: 2,
            height: 64,
            decoration: BoxDecoration(
              color: WhatsNewScreen._red,
              borderRadius: BorderRadius.circular(AppRadius.xs),
              boxShadow: [
                BoxShadow(
                  color: WhatsNewScreen._red.withValues(alpha: 0.6),
                  blurRadius: 10,
                ),
              ],
            ),
          ),
          // After: clean symbol on Nothing plate
          Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.24),
                  ),
                ),
                child: const Icon(
                  Icons.android_rounded,
                  size: 32,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              const Text(
                'AFTER',
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w700,
                  color: WhatsNewScreen._red,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DarkLightVisual extends StatelessWidget {
  const _DarkLightVisual();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: WhatsNewScreen._cardRaised,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: const Color(0xFF0E0E10),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: Colors.white,
              size: 30,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.xs,
            ),
            decoration: ShapeDecoration(
              color: WhatsNewScreen._red.withValues(alpha: 0.16),
              shape: StadiumBorder(
                side: BorderSide(
                  color: WhatsNewScreen._red.withValues(alpha: 0.5),
                ),
              ),
            ),
            child: const Icon(
              Icons.swap_horiz_rounded,
              color: WhatsNewScreen._red,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: const Color(0xFFF3F3F6),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: const Icon(
              Icons.bolt_rounded,
              color: Color(0xFF111113),
              size: 30,
            ),
          ),
        ],
      ),
    );
  }
}

class _ImportSyncVisual extends StatelessWidget {
  const _ImportSyncVisual({required this.isIt});

  final bool isIt;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: WhatsNewScreen._cardRaised,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: WhatsNewScreen._red.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.phone_android_rounded,
              color: WhatsNewScreen._red,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              isIt ? 'Solo app installate' : 'Installed apps only',
              style: const TextStyle(
                fontSize: AppType.body,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          const Icon(
            Icons.sync_rounded,
            color: WhatsNewScreen._red,
            size: 20,
          ),
          const SizedBox(width: AppSpace.xs),
          Text(
            'SYNC',
            style: TextStyle(
              fontSize: AppType.label,
              fontWeight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlsVisual extends StatelessWidget {
  const _ControlsVisual({required this.isIt});

  final bool isIt;

  @override
  Widget build(BuildContext context) {
    Widget chip(IconData icon, String text, {bool accent = false}) => Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.sm,
      ),
      decoration: ShapeDecoration(
        color: accent
            ? WhatsNewScreen._red.withValues(alpha: 0.16)
            : WhatsNewScreen._cardRaised,
        shape: StadiumBorder(
          side: BorderSide(
            color: accent
                ? WhatsNewScreen._red.withValues(alpha: 0.5)
                : WhatsNewScreen._border,
          ),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 16,
            color: accent ? WhatsNewScreen._red : Colors.white,
          ),
          const SizedBox(width: AppSpace.xs),
          Text(
            text,
            style: const TextStyle(
              fontSize: AppType.label,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );

    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        chip(Icons.palette_outlined, 'Icon style'),
        chip(Icons.sync_rounded, isIt ? 'Applica ultime' : 'Apply latest'),
        chip(
          Icons.cleaning_services_outlined,
          isIt ? 'Reset pack' : 'Pack reset',
          accent: true,
        ),
      ],
    );
  }
}

class _DoneButton extends StatelessWidget {
  const _DoneButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return NPrimaryButton(
      label: label,
      onPressed: onTap,
    );
  }
}
