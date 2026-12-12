import 'package:flutter_test/flutter_test.dart';
import 'package:mync/ui/queues_page.dart' show remapAfterMove;
import 'package:mync/library/track_sort.dart';
import 'package:mync/player/queue.dart';

void main() {
  test('Auswahl wandert beim Verschieben mit', () {
    // 0 1 2 3 4, 1 nach unten auf 3: 0 2 3 1 4
    expect(remapAfterMove({1}, 1, 3), {3});
    expect(remapAfterMove({1, 2, 4}, 1, 3), {3, 1, 4});
    // 3 nach oben auf 1: 0 3 1 2 4
    expect(remapAfterMove({3, 1, 0}, 3, 1), {1, 2, 0});
    expect(remapAfterMove(<int>{}, 0, 2), <int>{});
  });

  test('Sortieren: laufender Titel bleibt der laufende', () {
    final q = PlayQueue(
      id: 'q',
      name: 'Q',
      items: ['c.mp3', 'a.mp3', 'b.mp3'],
      index: 2,
    );
    q.sortBy((a, b) => a.compareTo(b));
    expect(q.items, ['a.mp3', 'b.mp3', 'c.mp3']);
    expect(q.current, 'b.mp3');
    q.sortBy((a, b) => b.compareTo(a));
    expect(q.items, ['c.mp3', 'b.mp3', 'a.mp3']);
    expect(q.current, 'b.mp3');
  });

  test('Sortieren nach Alter, bei Gleichstand nach Name', () {
    const ages = {'a': 3, 'b': 1, 'c': 3};
    List<String> sorted(TrackSort s) =>
        ages.keys.toList()..sort((x, y) => s.compare(x, ages[x]!, y, ages[y]!));
    expect(sorted(TrackSort.newest), ['a', 'c', 'b']);
    expect(sorted(TrackSort.oldest), ['b', 'a', 'c']);
    expect(sorted(TrackSort.nameDesc), ['c', 'b', 'a']);
  });
}
