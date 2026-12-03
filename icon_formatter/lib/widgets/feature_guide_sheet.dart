import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/theme.dart';

/// Mini-confronto visivo "Prima / Dopo" per AI Icon Enhancer
/// (usato in Onboarding, Impostazioni ed Editor).
class AiEnhancerComparePreview extends StatelessWidget {
  const AiEnhancerComparePreview({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final boxSize = compact ? 52.0 : 68.0;
    return Container(
      padding: EdgeInsets.all(compact ? AppSpace.md : AppSpace.lg),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: t.text3.withValues(alpha: 0.16)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: boxSize,
                  height: boxSize,
                  decoration: BoxDecoration(
                    color: const Color(0xFF141416),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: t.text3.withValues(alpha: 0.25)),
                  ),
                  child: CustomPaint(painter: _PixelatedIconPainter(crisp: false)),
                ),
                const SizedBox(height: 6),
                Text(
                  'Prima (sgranata)',
                  style: TextStyle(fontSize: 11, color: t.text2),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Icon(Icons.arrow_forward_rounded, size: 20, color: t.text2),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: boxSize,
                  height: boxSize,
                  decoration: BoxDecoration(
                    color: const Color(0xFF141416),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFD71921).withValues(alpha: 0.6)),
                  ),
                  child: CustomPaint(painter: _PixelatedIconPainter(crisp: true)),
                ),
                const SizedBox(height: 6),
                Text(
                  'Dopo (AI Enhancer)',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: t.text,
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

class _PixelatedIconPainter extends CustomPainter {
  _PixelatedIconPainter({required this.crisp});

  final bool crisp;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.27;
    if (crisp) {
      final p = Paint()
        ..color = const Color(0xFFF4F4F6)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..isAntiAlias = true;
      canvas.drawCircle(c, r, p);
      canvas.drawLine(
        Offset(c.dx - r * 0.45, c.dy),
        Offset(c.dx + r * 0.45, c.dy),
        p,
      );
      canvas.drawLine(
        Offset(c.dx, c.dy - r * 0.45),
        Offset(c.dx, c.dy + r * 0.45),
        p,
      );
    } else {
      // Simula bordi a gradini/sfocati a bassa risoluzione
      final block = size.width / 9;
      final p = Paint()
        ..color = const Color(0x99D8D8DC)
        ..isAntiAlias = false;
      for (final off in const [
        Offset(2, 2), Offset(3, 2), Offset(4, 2), Offset(5, 2), Offset(6, 2),
        Offset(2, 3), Offset(6, 3),
        Offset(2, 4), Offset(3, 4), Offset(4, 4), Offset(5, 4), Offset(6, 4),
        Offset(4, 3), Offset(4, 5),
        Offset(2, 5), Offset(6, 5),
        Offset(2, 6), Offset(3, 6), Offset(4, 6), Offset(5, 6), Offset(6, 6),
      ]) {
        canvas.drawRect(
          Rect.fromLTWH(off.dx * block, off.dy * block, block * 0.92, block * 0.92),
          p,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelatedIconPainter old) => old.crisp != crisp;
}

/// Guida Interattiva "Come funziona N-Studio" (richiamabile da Studio, Icone e Impostazioni).
Future<void> showFeatureGuideSheet(BuildContext context) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (ctx, scroll) => ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, 8, AppSpace.lg, 24),
        children: [
          Text('Come funziona N-Studio', style: UiText.sheetTitle(ctx)),
          const SizedBox(height: 4),
          Text(
            'Panoramica rapida di tutte le funzioni nuove e storiche.',
            style: TextStyle(fontSize: 13, color: Palette.text2),
          ),
          const SizedBox(height: AppSpace.md),
          const _GuideCategory(
            icon: Icons.auto_fix_high_rounded,
            title: 'Studio & Pulizia',
            summary:
                'Ripulisci rimuove sfondi pieni o sfumati lasciando solo il simbolo sopra il plate.\n'
                'Blocco proporzioni 1:1 mantiene identiche dimensioni e posizione dei pack importati; il ritaglio full-bleed adatta mappe/widget come Maps.',
            example: 'Esempio: importa un pack o le tue app e premi "Pulisci tutte".',
          ),
          const _GuideCategory(
            icon: Icons.brightness_6_rounded,
            title: 'Tema Chiaro & Scuro',
            summary:
                'Quando "Icone chiare e scure" è attivo, ogni pulizia genera insieme sia la variante Dark (#141416) sia Light (Lucent #F4F4F6).\n'
                'In modalità Light i loghi bianchi o argento vengono rimappati in antracite per restare nitidi.',
            example: 'Esempio: ChatGPT e GitHub diventano scuri su plate chiaro senza toccare il tema.',
          ),
          const _GuideCategory(
            icon: Icons.style_outlined,
            title: 'Quick Review',
            summary:
                'Scorri le icone come carte: a destra per approvare, a sinistra per escludere dal pack.\n'
                'Il pulsante centrale Annulla riporta subito indietro la carta precedente in caso di errore.',
            example: 'Esempio: tocca "Revisiona" in Studio per controllare 100 icone in 30 secondi.',
          ),
          const _GuideCategory(
            icon: Icons.dashboard_customize_outlined,
            title: 'Tab Icone & Esportazione',
            summary:
                'Da Studio trasferisce le icone pulite; Abbina le collega alle app installate; Applica ultime sincronizza le modifiche.\n'
                'Puoi creare pack parziali ("Includi solo selezionate"), salvare backup .nip o esportare/installare l\'APK.',
            example: 'Esempio: seleziona 6 app in Studio -> "Includi solo selezionate" -> "Manda al Pack".',
          ),
          const _GuideCategory(
            icon: Icons.tune_rounded,
            title: 'Modifica Icona (Editor)',
            summary:
                'AI Icon Enhancer (Spento / Naturale / Nitido) rifinisce contorni sgranati e tratti sottili.\n'
                'In Regolazioni avanzate trovi Mantieni bianco interno, Rifinitura bordi, forma e colore del plate.',
            example: 'Esempio: attiva "Mantieni bianco interno" su icone con testo o occhi bianchi.',
          ),
          const SizedBox(height: AppSpace.md),
          const AiEnhancerComparePreview(compact: true),
        ],
      ),
    ),
  );
}

class _GuideCategory extends StatelessWidget {
  const _GuideCategory({
    required this.icon,
    required this.title,
    required this.summary,
    required this.example,
  });

  final IconData icon;
  final String title;
  final String summary;
  final String example;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Palette.card,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: Palette.text3.withValues(alpha: 0.14)),
      ),
      child: ExpansionTile(
        leading: Icon(icon, size: 20, color: Palette.text),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: Palette.text,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Text(
            summary,
            style: TextStyle(fontSize: 13, height: 1.4, color: Palette.text2),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              example,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Palette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
