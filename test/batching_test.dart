import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_tutor/services/batching.dart';

void main() {
  group('chunkEvenly', () {
    test('9 заголовков → 3 порции по 3', () {
      final batches = chunkEvenly(List.generate(9, (i) => 't$i'));
      expect(batches.map((b) => b.length).toList(), [3, 3, 3]);
    });

    test('12 заголовков → 3 порции по 4', () {
      final batches = chunkEvenly(List.generate(12, (i) => 't$i'));
      expect(batches.map((b) => b.length).toList(), [4, 4, 4]);
    });

    test('10 заголовков → 4+3+3, без хвоста из одной карточки', () {
      final batches = chunkEvenly(List.generate(10, (i) => 't$i'));
      expect(batches.map((b) => b.length).toList(), [4, 3, 3]);
      expect(batches.expand((b) => b).length, 10);
    });

    test('никогда не больше maxPerBatch', () {
      for (var n = 1; n <= 30; n++) {
        final batches =
            chunkEvenly(List.generate(n, (i) => 't$i'), maxPerBatch: 4);
        for (final batch in batches) {
          expect(batch.length, lessThanOrEqualTo(4));
          expect(batch, isNotEmpty);
        }
        expect(batches.expand((b) => b).length, n);
      }
    });

    test('сохраняет порядок и содержимое', () {
      final items = ['a', 'b', 'c', 'd', 'e'];
      final flat = chunkEvenly(items, maxPerBatch: 3).expand((b) => b).toList();
      expect(flat, items);
    });

    test('пустой список → нет порций', () {
      expect(chunkEvenly(const <String>[]), isEmpty);
    });

    test('один элемент → одна порция', () {
      expect(chunkEvenly(['x']), [
        ['x']
      ]);
    });
  });
}
