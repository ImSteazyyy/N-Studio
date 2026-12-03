import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/pack_source_filter.dart';

void main() {
  const comps = {
    'com_a': ('com.a', '.Main'),
    'com_b': ('com.b', '.Main'),
  };

  test('a component in several densities keeps the highest one', () {
    final rels = [
      'drawable-mdpi/com_a.png',
      'drawable-xxxhdpi/com_a.png',
      'drawable-hdpi/com_a.png',
      'drawable-xxhdpi/com_b.png',
      'drawable-mdpi/com_b.png',
    ];
    final keep = packIconIndexes(rels, comps);
    expect(keep, [1, 3]);
    expect(rels[keep[0]], 'drawable-xxxhdpi/com_a.png');
    expect(rels[keep[1]], 'drawable-xxhdpi/com_b.png');
  });

  test('a tie in density keeps the first listed drawable', () {
    final rels = ['drawable-xhdpi/com_a.png', 'drawable-xhdpi/com_a.png'];
    expect(packIconIndexes(rels, comps), [0]);
  });

  test('a plain folder keeps every image in order', () {
    final rels = ['drawable-mdpi/x.png', 'drawable-xxxhdpi/x.png'];
    expect(packIconIndexes(rels, const {}), [0, 1]);
  });

  test('copies in icons/ and calendar day drawables are left out', () {
    final rels = [
      'icons/com_a.png',
      'drawable-xxxhdpi/calendar_com_a_3.png',
      'drawable-mdpi/com_a.png',
    ];
    expect(packIconIndexes(rels, comps), [2]);
  });
}
