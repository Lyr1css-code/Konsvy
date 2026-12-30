import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_tutor/models.dart';
import 'package:lecture_tutor/services/prompt.dart';
import 'package:lecture_tutor/storage.dart';

void main() {
  group('targetTopicCardCount', () {
    test('растёт вместе с числом вопросов', () {
      expect(targetTopicCardCount(5), 6);
      expect(targetTopicCardCount(10), 9);
      expect(targetTopicCardCount(15), 12);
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

    test('на 5 вопросах просит лаконичность', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 5,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('Пиши лаконично'));
      expect(prompt, contains('2–4 коротких предложения'));
      expect(prompt, contains('15–25 секунд'));
      expect(prompt, isNot(contains('развёрнуто и структурно')));
    });

    test('на 10 и 15 вопросах просит подробную лекцию', () {
      for (final count in [10, 15]) {
        final prompt = buildTopicPrompt(
          topic: 'фотосинтез',
          quizCount: count,
          style: ExplainStyle.simple,
        );

        expect(prompt, contains('полную, но структурированную лекцию'));
        expect(prompt, contains('развёрнуто и структурно'));
        expect(prompt, contains('не сокращай её ради краткости'));
        expect(prompt, isNot(contains('2–4 коротких предложения')));
      }
    });

    test('подробный стиль «экзамен» включает подробную лекцию и на 5 вопросах',
        () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 5,
        style: ExplainStyle.exam,
      );

      expect(prompt, contains('развёрнуто и структурно'));
      expect(prompt, isNot(contains('2–4 коротких предложения')));
    });
  });

  group('isDetailedTopic', () {
    test('10/15 вопросов или стиль «экзамен» — подробно', () {
      expect(isDetailedTopic(5, ExplainStyle.simple), isFalse);
      expect(isDetailedTopic(10, ExplainStyle.simple), isTrue);
      expect(isDetailedTopic(15, ExplainStyle.simple), isTrue);
      expect(isDetailedTopic(5, ExplainStyle.exam), isTrue);
    });
  });

  group('уточнения пользователя', () {
    test('включаются в промпт режима «по теме»', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 10,
        style: ExplainStyle.simple,
        notes: 'упор на даты',
      );

      expect(prompt, contains('Пожелания пользователя'));
      expect(prompt, contains('упор на даты'));
    });

    test('без уточнений блок не добавляется', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 5,
        style: ExplainStyle.simple,
      );

      expect(prompt, isNot(contains('Пожелания пользователя')));
    });
  });

  group('двухшаговые промпты', () {
    test('шаг план просит только заголовки карточек', () {
      final prompt = buildTopicPlanPrompt(
        topic: 'фотосинтез',
        quizCount: 15,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('шаг 1 из 3'));
      expect(prompt, contains('"cards"'));
      expect(prompt, isNot(contains('"summary_cards"')));
    });

    test('порция карточек содержит только свои заголовки и уточнения', () {
      final prompt = buildTopicCardsBatchPrompt(
        topic: 'фотосинтез',
        lectureTitle: 'Фотосинтез',
        cardTitles: const ['Хлорофилл', 'Световая фаза', 'Тёмновая фаза'],
        style: ExplainStyle.simple,
        notes: 'упор на даты',
      );

      expect(prompt, contains('шаг 2 из 3'));
      expect(prompt, contains('Ровно 3 карточек'));
      expect(prompt, contains('1. Хлорофилл'));
      expect(prompt, contains('3. Тёмновая фаза'));
      expect(prompt, contains('упор на даты'));
      expect(prompt, isNot(contains('"quiz"')));
    });

    test('шаг 1 просит только карточки', () {
      final prompt = buildTopicCardsPrompt(
        topic: 'фотосинтез',
        quizCount: 15,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('шаг 1 из 2'));
      expect(prompt, contains('НЕ составляй тест'));
      expect(prompt, contains('"summary_cards"'));
      expect(prompt, isNot(contains('"quiz"')));
    });

    test('шаг 2 строит тест по готовым карточкам', () {
      final prompt = buildTopicQuizPrompt(
        topic: 'фотосинтез',
        cards: const [
          SummaryCard(
            topic: 'Хлорофилл',
            explanation: 'Пигмент',
            takeaway: 'Ловит свет',
          ),
        ],
        quizCount: 15,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('шаг 2 из 2'));
      expect(prompt, contains('Хлорофилл'));
      expect(prompt, contains('Ровно 15 вопросов'));
      expect(prompt, contains('правдоподобные дистракторы'));
    });
  });

  group('качество теста', () {
    test('промпт «по теме» содержит правила теста', () {
      final prompt = buildTopicPrompt(
        topic: 'фотосинтез',
        quizCount: 10,
        style: ExplainStyle.simple,
      );

      expect(prompt, contains('правдоподобные дистракторы'));
      expect(prompt, contains('A/B/C/D'));
      expect(prompt, contains('причинно-следственные'));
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
