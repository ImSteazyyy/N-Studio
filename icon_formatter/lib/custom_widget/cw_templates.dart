import '../app/design_tokens.dart';
import 'cw_model.dart';

/// Starter widgets. Only synthetic shapes and text: no artwork, no app icons.
/// Colours come from the theme tokens of the current brightness, so a template
/// fits light and dark mode. The ids are fixed; the store gives each new copy
/// its own id.
List<CwWidget> cwTemplates(AppTokens t) {
  final fg = t.fg.toARGB32();
  final card = t.card.toARGB32();
  final control = t.control.toARGB32();
  final ok = t.ok.toARGB32();
  final text2 = t.text2.toARGB32();
  return [
    CwWidget(
      id: 'tpl-clock',
      name: '',
      cols: 2,
      rows: 2,
      background: card,
      radius: 0.2,
      layers: [
        CwLayer(
          id: 'clock',
          kind: CwLayerKind.text,
          x: 0.05,
          y: 0.25,
          w: 0.9,
          h: 0.5,
          color: fg,
          text: '{HH}:{mm}',
          size: 0.55,
          align: CwAlign.center,
        ),
      ],
    ),
    CwWidget(
      id: 'tpl-date',
      name: '',
      cols: 4,
      rows: 2,
      background: card,
      radius: 0.2,
      layers: [
        CwLayer(
          id: 'date',
          kind: CwLayerKind.text,
          x: 0.06,
          y: 0.14,
          w: 0.6,
          h: 0.3,
          color: fg,
          text: '{ddd} {d} {MMM}',
          size: 0.22,
          align: CwAlign.start,
        ),
        CwLayer(
          id: 'time',
          kind: CwLayerKind.text,
          x: 0.06,
          y: 0.46,
          w: 0.6,
          h: 0.42,
          color: text2,
          text: '{HH}:{mm}',
          size: 0.4,
          align: CwAlign.start,
        ),
        CwLayer(
          id: 'battery',
          kind: CwLayerKind.progress,
          x: 0.7,
          y: 0.2,
          w: 0.26,
          h: 0.6,
          color: ok,
          fill: control,
          sw: 0.08,
          prog: CwProgressStyle.arc,
        ),
        CwLayer(
          id: 'battery-text',
          kind: CwLayerKind.text,
          x: 0.7,
          y: 0.36,
          w: 0.26,
          h: 0.28,
          color: fg,
          text: '{bat}',
          size: 0.22,
          align: CwAlign.center,
        ),
      ],
    ),
    CwWidget(
      id: 'tpl-dock',
      name: '',
      cols: 4,
      rows: 1,
      background: 0x00000000,
      radius: 0.2,
      layers: [
        for (var i = 0; i < 4; i++)
          CwLayer(
            id: 'dock$i',
            kind: CwLayerKind.shape,
            x: 0.03 + i * 0.24,
            y: 0.12,
            w: 0.2,
            h: 0.76,
            shape: CwShape.rounded,
            fill: control,
            corner: 0.3,
          ),
      ],
    ),
    const CwWidget(id: 'tpl-blank', name: '', cols: 2, rows: 2),
  ];
}
