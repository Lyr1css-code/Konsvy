import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lecture_tutor/services/file_parser.dart';
import 'package:lecture_tutor/services/gemini.dart';

const _lectureJson = '{"title":"Лекция","summary_cards":'
    '[{"topic":"Тема","explanation":"Объяснение","takeaway":"Вывод"}],'
    '"quiz":[]}';

String _body(
  List<Object?> parts, {
  String? finishReason,
  Map<String, dynamic>? promptFeedback,
}) =>
    jsonEncode({
      'candidates': [
        {
          'content': {'parts': parts},
          if (finishReason != null) 'finishReason': finishReason,
        },
      ],
      if (promptFeedback != null) 'promptFeedback': promptFeedback,
    });

void main() {
  group('parseResponseBody', () {
    test('снимает markdown-обёртку ```json … ```', () {
      final result =
          GeminiService.parseResponseBody(_body([{'text': '```json\n'
              '$_lectureJson\n```'}]));
      expect(result.title, 'Лекция');
      expect(result.cards.single.topic, 'Тема');
    });

    test('склеивает все непустые текстовые части', () {
      final result = GeminiService.parseResponseBody(_body([
        {'text': ''},
        {'text': '```json\n{"title":"A",'},
        {'text': '"summary_cards":[{"topic":"T",'},
        {'text': '"explanation":"E","takeaway":"K"}],"quiz":[]}\n```'},
      ]));
      expect(result.title, 'A');
      expect(result.cards.single.explanation, 'E');
    });

    test('перемешивает варианты, сохраняя правильный ответ', () {
      const json = '{"title":"Т","summary_cards":[{"topic":"a",'
          '"explanation":"b","takeaway":"c"}],"quiz":[{"question":"q",'
          '"options":["неверный 1","правильный","неверный 2","неверный 3"],'
          '"correct_index":1,"explanation":"e"}]}';
      final result = GeminiService.parseResponseBody(_body([{'text': json}]));
      final q = result.quiz.single;
      expect(q.options[q.correctIndex], 'правильный');
      expect(q.options.toSet(),
          {'неверный 1', 'правильный', 'неверный 2', 'неверный 3'});
    });

    test('пустые части → сообщение с finishReason', () {
      expect(
        () => GeminiService.parseResponseBody(
            _body([{'text': ''}], finishReason: 'MAX_TOKENS')),
        throwsA(isA<GeminiException>().having(
            (e) => e.message, 'message', contains('MAX_TOKENS'))),
      );
    });

    test('blockReason попадает в сообщение', () {
      expect(
        () => GeminiService.parseResponseBody(jsonEncode({
          'promptFeedback': {'blockReason': 'SAFETY'},
        })),
        throwsA(isA<GeminiException>().having(
            (e) => e.message, 'message', contains('SAFETY'))),
      );
    });

    test('ошибка сервера показывается как есть', () {
      expect(
        () => GeminiService.parseResponseBody(jsonEncode({
          'error': {
            'message': 'The model is overloaded',
            'status': 'UNAVAILABLE',
          },
        })),
        throwsA(isA<GeminiException>().having(
            (e) => e.message, 'message', contains('overloaded'))),
      );
    });

    test('не-JSON ответ → понятная ошибка формата', () {
      expect(
        () => GeminiService.parseResponseBody(
            _body([{'text': 'Привет! Вот твои карточки.'}])),
        throwsA(isA<GeminiException>().having(
            (e) => e.message, 'message', contains('неожиданном формате'))),
      );
    });
  });

  group('parseTopicPlanBody', () {
    test('разбирает заголовок и названия карточек', () {
      final plan = GeminiService.parseTopicPlanBody(_body([
        {'text': '{"title":"Фотосинтез","cards":["Хлорофилл","Световая фаза"]}'}
      ]));

      expect(plan.title, 'Фотосинтез');
      expect(plan.cardTitles, ['Хлорофилл', 'Световая фаза']);
    });

    test('принимает карточки-объекты с полем topic', () {
      final plan = GeminiService.parseTopicPlanBody(_body([
        {'text': '{"title":"T","cards":[{"topic":"A"},{"topic":"B"}]}'}
      ]));

      expect(plan.cardTitles, ['A', 'B']);
    });

    test('снимает markdown-обёртку', () {
      final plan = GeminiService.parseTopicPlanBody(_body([
        {'text': '```json\n{"title":"T","cards":["A"]}\n```'}
      ]));

      expect(plan.cardTitles, ['A']);
    });

    test('пустой план → понятная ошибка', () {
      expect(
        () => GeminiService.parseTopicPlanBody(
            _body([{'text': '{"title":"T","cards":[]}'}])),
        throwsA(isA<GeminiException>()
            .having((e) => e.message, 'message', contains('план'))),
      );
    });
  });

  group('isTransientStatus', () {
    test('502/503/504/520/522/524/429 — временные, повторяем', () {
      for (final code in [429, 502, 503, 504, 520, 522, 524]) {
        expect(GeminiService.isTransientStatus(code), isTrue, reason: '$code');
      }
    });

    test('200/400/401/403/404 — не временные', () {
      for (final code in [200, 400, 401, 403, 404]) {
        expect(GeminiService.isTransientStatus(code), isFalse,
            reason: '$code');
      }
    });

    test('до 2 повторов с паузами 1.5 с и 3 с', () {
      expect(GeminiService.maxTransientRetries, 2);
    });
  });

  group('cleanJsonResponse', () {
    test('слипшийся забор ```json{...}```', () {
      expect(cleanJsonResponse('```json{"a":1}```'), '{"a":1}');
    });

    test('забор отдельными строками и текст вокруг', () {
      expect(
        cleanJsonResponse('Вот результат:\n```JSON\n{"a":1}\n```\nГотово'),
        '{"a":1}',
      );
    });

    test('чистый JSON не меняется', () {
      expect(cleanJsonResponse(' {"a":1} '), '{"a":1}');
    });
  });

  group('isMalformedFunctionCall', () {
    test('распознаёт finishReason MALFORMED_FUNCTION_CALL', () {
      final body = _body(const [], finishReason: 'MALFORMED_FUNCTION_CALL');
      expect(GeminiService.isMalformedFunctionCall(body), isTrue);
    });

    test('распознаёт ошибку прокси-воркера EMPTY_RESPONSE', () {
      final body = jsonEncode({
        'code': 'EMPTY_RESPONSE',
        'finish_reason': 'MALFORMED_FUNCTION_CALL',
      });
      expect(GeminiService.isMalformedFunctionCall(body), isTrue);
    });

    test('обычный ответ и другие причины — false', () {
      expect(GeminiService.isMalformedFunctionCall(_body([{'text': 'ok'}])),
          isFalse);
      expect(
        GeminiService.isMalformedFunctionCall(
            _body(const [], finishReason: 'MAX_TOKENS')),
        isFalse,
      );
    });
  });
}
