import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_tutor/services/prompt.dart';
import 'package:lecture_tutor/storage.dart';

void main() {
  group('targetTopicCardCount', () {
    test('растёт вместе с числом вопросов', () {
      expect(targetTopicCardCount(5), 6);
      expect(targetTopicCardCount(10), 8);
      expect(targetTopicCardCount(15), 10);
    });
  });

  group('buildTopicPrompt', () {
    test('включает тему, число вопросов и контракт JSON', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 10,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('фотосинтез'));
      expect(prompt, contains('ровно из 10 вопросов'));
      expect(prompt, contains('"summary_cards"'));
      expect(prompt, contains('"quiz"'));
      expect(prompt, contains('Ровно 10 вопросов в quiz'));
    });

    test('добавляет блок проверки фактов при grounding', () {
      final without = buildTopicPrompt(
        topic: 'законы Ньютона',
        quizCount: 5,
        style: ExplainStyle.brief,
      );
      final withGrounding = buildTopicPrompt(
        topic: 'законы Ньютона',
        quizCount: 5,
        style: ExplainStyle.brief,
        grounding: true,
      );

      expect(without, isNot(contains('Google Search')));
      expect(withGrounding, contains('Google Search'));
    });

    test('просит лаконичность, чтобы уложиться в лимит времени', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 10,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('Пиши лаконично'));
      expect(prompt, contains('2–4 коротких предложения'));
      expect(prompt, contains('15–25 секунд'));
    });
  });

  group('buildAnalysisPrompt', () {
    test('выбирает промпт по теме, когда тема задана', () {
      final prompt = buildAnalysisPrompt(
        sourceName: 'Тема: теория вероятностей',
        lectureText: '',
        quizCount: 10,
        style: ExplainStyle.exam,
        topic: '  теория вероятностей  ',
      );

      expect(prompt, contains('Тема: "теория вероятностей"'));
      expect(prompt, isNot(contains('Ниже — текст лекции/конспекта')));
    });

    test('выбирает промпт разбора без темы', () {
      final prompt = buildAnalysisPrompt(
        sourceName: 'конспект.txt',
        lectureText: 'Текст лекции про клетку.',
        quizCount: 5,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('Ниже — текст лекции/конспекта'));
      expect(prompt, isNot(contains('Тема: "')));
    });
  });
}
