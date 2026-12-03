import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/density_dedupe.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

PackImage _img(String rel, {int size = 1}) => PackImage(
  rel: rel,
  abs: '/fake/$rel#$size',
  outputRel: rel,
  width: 48,
  height: 48,
);

void main() {
  test('rank order: nodpi/anydpi > xxxhdpi > ... > mdpi', () {
    expect(densityRank('drawable-nodpi/a.png'), 8);
    expect(densityRank('drawable-anydpi/a.png'), 8);
    expect(densityRank('drawable-xxxhdpi/a.png'), 7);
    expect(densityRank('drawable-xxhdpi/a.png'), 6);
    expect(densityRank('drawable-xhdpi/a.png'), 5);
    expect(densityRank('drawable-hdpi/a.png'), 4);
    expect(densityRank('drawable-mdpi/a.png'), 3);
    expect(densityRank('a.png'), 0);
  });

  test('five densities of the same app collapse to the highest one', () {
    final imgs = [
      for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'])
        _img('drawable-$d/com_a.png'),
      _img('drawable-nodpi/com_b.png'),
      _img('drawable-xxxhdpi/com_b.png'),
    ];
    final out = dedupeDensityImages(imgs);
    expect(out.length, 2);
    expect(out.firstWhere((i) => i.rel.contains('com_a')).rel, 'drawable-xxxhdpi/com_a.png');
    expect(out.firstWhere((i) => i.rel.contains('com_b')).rel, 'drawable-nodpi/com_b.png');
  });

  test('same density: the larger file wins, then the first one', () {
    final a = _img('drawable-xhdpi/x.png', size: 10);
    final b = _img('drawable-xhdpi/x.png', size: 99);
    final out = dedupeDensityImages([a, b], sizeOf: (path) => int.parse(path.split('#').last));
    expect(out.single.abs, b.abs);
    final tie = dedupeDensityImages([a, _img('drawable-xhdpi/x.png', size: 10)], sizeOf: (_) => 5);
    expect(tie.single.abs, a.abs);
  });

  test('images outside density folders are kept untouched', () {
    final out = dedupeDensityImages([_img('plain/x.png'), _img('plain/x.png')]);
    expect(out.length, 2);
  });
}
