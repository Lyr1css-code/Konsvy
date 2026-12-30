import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_tutor/models.dart';

QuizQuestion _question(List<String> options, int correctIndex) => QuizQuestion(
      question: 'Вопрос?',
      options: options,
      correctIndex: correctIndex,
      explanation: 'Потому что.',
    );

void main() {
  group('shuffleQuizOptions', () {
    test('correctIndex всегда указывает на тот же правильный текст', () {
      for (var seed = 0; seed < 100; seed++) {
        final q = _question(
            ['правильный', 'дистрактор 1', 'дистрактор 2', 'дистрактор 3'], 0);
        final out = shuffleQuizOptions([q], random: Random(seed)).single;

        expect(out.options[out.correctIndex], 'правильный');
        expect(out.options.length, q.options.length);
        expect(out.options.toSet(), q.options.toSet());
      }
    });

    test('правильный ответ встречается во всех позициях A/B/C/D', () {
      final positions = <int>{};
      for (var seed = 0; seed < 200; seed++) {
        final q = _question(['correct', 'b', 'c', 'd'], 0);
        positions
            .add(shuffleQuizOptions([q], random: Random(seed)).single.correctIndex);
      }
      expect(positions, {0, 1, 2, 3});
    });

    test('некорректный индекс не ломает вопрос', () {
      final q = _question(['a', 'b'], 9);
      final out = shuffleQuizOptions([q], random: Random(1)).single;
      expect(out.options, q.options);
      expect(out.correctIndex, 9);
    });

    test('не меняет исходный список', () {
      final original = _question(['a', 'b', 'c', 'd'], 2);
      shuffleQuizOptions([original], random: Random(7));
      expect(original.options, ['a', 'b', 'c', 'd']);
      expect(original.correctIndex, 2);
    });
  });
}
