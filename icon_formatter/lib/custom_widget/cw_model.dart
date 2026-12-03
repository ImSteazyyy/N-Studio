/// Custom home-screen widget: a versioned, JSON-serialisable description of a
/// background and a stack of layers. The same JSON is drawn by the Flutter
/// preview (cw_preview.dart) and by the Kotlin renderer (CustomWidget.kt).
/// Units and key names are fixed in docs/WIDGETS.md, section "Custom widgets".
library;

/// Schema version written to every widget. Readers accept older versions and
/// ignore keys they do not know.
const int kCwSchemaVersion = 1;

/// Grid sizes the editor offers, as (columns, rows) of the launcher grid.
const List<(int, int)> kCwSizes = [(2, 2), (4, 2), (4, 1)];

/// Most layers one widget may hold (keeps the Kotlin render cheap).
const int kCwMaxLayers = 24;

enum CwLayerKind { text, shape, image, icon, progress }

enum CwShape { rect, rounded, circle }

enum CwAlign { start, center, end }

enum CwFont { doto, sans, serif, mono }

enum CwProgressStyle { arc, bar }

double _unit(num v) => _range(v.toDouble(), 0, 1);

double _range(double v, double lo, double hi) => v.isNaN ? lo : (v < lo ? lo : (v > hi ? hi : v));

T _enumByName<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// One layer. Geometry is relative to the widget box: `x` and `y` are the
/// top-left corner, `w` and `h` the size, all in 0..1. `rot` turns the layer
/// clockwise, in degrees, around the centre of its box. `size` is the font size
/// as a fraction of the widget height. Colours are ARGB ints.
class CwLayer {
  const CwLayer({
    required this.id,
    required this.kind,
    this.x = 0.1,
    this.y = 0.1,
    this.w = 0.8,
    this.h = 0.8,
    this.rot = 0,
    this.op = 1,
    this.color = 0xFFFFFFFF,
    this.text = '',
    this.size = 0.3,
    this.font = CwFont.doto,
    this.align = CwAlign.center,
    this.shape = CwShape.rect,
    this.fill = 0x00000000,
    this.stroke = 0x00000000,
    this.sw = 0.02,
    this.corner = 0.25,
    this.asset = '',
    this.pkg = '',
    this.prog = CwProgressStyle.arc,
  });

  final String id;
  final CwLayerKind kind;
  final double x;
  final double y;
  final double w;
  final double h;
  final double rot;
  final double op;
  final int color;
  final String text;
  final double size;
  final CwFont font;
  final CwAlign align;
  final CwShape shape;
  final int fill;
  final int stroke;

  /// Stroke width as a fraction of the widget height.
  final double sw;

  /// Corner radius of a rounded shape, as a fraction of its shorter side.
  final double corner;

  /// File name inside the widget's asset folder (image and icon layers).
  final String asset;

  /// Package name of an icon layer, from the user's pack.
  final String pkg;
  final CwProgressStyle prog;

  CwLayer copyWith({
    String? id,
    CwLayerKind? kind,
    double? x,
    double? y,
    double? w,
    double? h,
    double? rot,
    double? op,
    int? color,
    String? text,
    double? size,
    CwFont? font,
    CwAlign? align,
    CwShape? shape,
    int? fill,
    int? stroke,
    double? sw,
    double? corner,
    String? asset,
    String? pkg,
    CwProgressStyle? prog,
  }) => CwLayer(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    x: x ?? this.x,
    y: y ?? this.y,
    w: w ?? this.w,
    h: h ?? this.h,
    rot: rot ?? this.rot,
    op: op ?? this.op,
    color: color ?? this.color,
    text: text ?? this.text,
    size: size ?? this.size,
    font: font ?? this.font,
    align: align ?? this.align,
    shape: shape ?? this.shape,
    fill: fill ?? this.fill,
    stroke: stroke ?? this.stroke,
    sw: sw ?? this.sw,
    corner: corner ?? this.corner,
    asset: asset ?? this.asset,
    pkg: pkg ?? this.pkg,
    prog: prog ?? this.prog,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'x': x,
    'y': y,
    'w': w,
    'h': h,
    'rot': rot,
    'op': op,
    'color': color,
    'text': text,
    'size': size,
    'font': font.name,
    'align': align.name,
    'shape': shape.name,
    'fill': fill,
    'stroke': stroke,
    'sw': sw,
    'corner': corner,
    'asset': asset,
    'pkg': pkg,
    'prog': prog.name,
  };

  /// Reads a layer. Missing keys take the defaults; numbers outside their
  /// range are clamped, so a damaged file still draws.
  factory CwLayer.fromJson(Map<String, Object?> j) {
    double d(String k, double fallback) => (j[k] as num?)?.toDouble() ?? fallback;
    int i(String k, int fallback) => (j[k] as num?)?.toInt() ?? fallback;
    return CwLayer(
      id: (j['id'] as String?) ?? '',
      kind: _enumByName(CwLayerKind.values, j['kind'], CwLayerKind.text),
      x: _unit(d('x', 0.1)),
      y: _unit(d('y', 0.1)),
      w: _unit(d('w', 0.8)),
      h: _unit(d('h', 0.8)),
      rot: _range(d('rot', 0), -360, 360),
      op: _unit(d('op', 1)),
      color: i('color', 0xFFFFFFFF),
      text: (j['text'] as String?) ?? '',
      size: _unit(d('size', 0.3)),
      font: _enumByName(CwFont.values, j['font'], CwFont.doto),
      align: _enumByName(CwAlign.values, j['align'], CwAlign.center),
      shape: _enumByName(CwShape.values, j['shape'], CwShape.rect),
      fill: i('fill', 0),
      stroke: i('stroke', 0),
      sw: _unit(d('sw', 0.02)),
      corner: _unit(d('corner', 0.25)),
      asset: (j['asset'] as String?) ?? '',
      pkg: (j['pkg'] as String?) ?? '',
      prog: _enumByName(CwProgressStyle.values, j['prog'], CwProgressStyle.arc),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CwLayer && _same(toJson(), other.toJson());

  @override
  int get hashCode => toJson().toString().hashCode;
}

/// One home-screen widget: its name, the grid size it is designed for, the
/// background and the layers, drawn bottom to top.
class CwWidget {
  const CwWidget({
    required this.id,
    required this.name,
    this.cols = 2,
    this.rows = 2,
    this.background = 0x00000000,
    this.radius = 0.2,
    this.layers = const [],
  });

  final String id;
  final String name;

  /// Designed grid size, in cells. The launcher may show the widget bigger.
  final int cols;
  final int rows;

  /// ARGB background. Alpha 0 means transparent.
  final int background;

  /// Corner radius of the background, as a fraction of its shorter side.
  final double radius;
  final List<CwLayer> layers;

  CwWidget copyWith({
    String? id,
    String? name,
    int? cols,
    int? rows,
    int? background,
    double? radius,
    List<CwLayer>? layers,
  }) => CwWidget(
    id: id ?? this.id,
    name: name ?? this.name,
    cols: cols ?? this.cols,
    rows: rows ?? this.rows,
    background: background ?? this.background,
    radius: radius ?? this.radius,
    layers: layers ?? this.layers,
  );

  Map<String, Object?> toJson() => {
    'v': kCwSchemaVersion,
    'id': id,
    'name': name,
    'cols': cols,
    'rows': rows,
    'bg': background,
    'radius': radius,
    'layers': [for (final l in layers) l.toJson()],
  };

  factory CwWidget.fromJson(Map<String, Object?> j) {
    final raw = (j['layers'] as List?) ?? const [];
    return CwWidget(
      id: (j['id'] as String?) ?? '',
      name: (j['name'] as String?) ?? '',
      cols: _range((j['cols'] as num?)?.toDouble() ?? 2, 1, 4).round(),
      rows: _range((j['rows'] as num?)?.toDouble() ?? 2, 1, 4).round(),
      background: (j['bg'] as num?)?.toInt() ?? 0,
      radius: _unit((j['radius'] as num?)?.toDouble() ?? 0.2),
      layers: [
        for (final l in raw.whereType<Map>().take(kCwMaxLayers))
          CwLayer.fromJson(Map<String, Object?>.from(l)),
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CwWidget && _same(toJson(), other.toJson());

  @override
  int get hashCode => toJson().toString().hashCode;
}

/// Deep equality of two JSON maps (used for the editor's change check).
bool _same(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_same(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
