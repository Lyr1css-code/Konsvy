import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import '../storage.dart';
import 'file_parser.dart';
import 'batching.dart';
import 'gemini.dart';
import 'net_errors.dart';
import 'prompt.dart';

/// Запрос к ИИ через прокси-воркер (Cloudflare Worker).
/// Воркер подставляет серверный ключ и проксирует в Gemini.
class ProxyService {
  static Future<LectureResult> analyze({
    required AppSettings settings,
    required String lectureText,
    required String sourceName,
    required int quizCount,
    List<ParseResult> images = const [],
    bool googleSearch = false,
    String topic = '',
    String notes = '',
    void Function(String stage)? onStage,
  }) async {
    final proxy = SettingsStore.proxyUrl.trim();
    if (proxy.isEmpty) {
      throw GeminiException('Прокси-воркер не настроен (DEFAULT_PROXY_URL).');
    }
    final validImages = [
      for (final img in images)
        if (img.imageBytes != null && img.imageMimeType != null) img,
    ];
    final hasImage = validImages.isNotEmpty;
    if (topic.trim().isEmpty && lectureText.trim().isEmpty && !hasImage) {
      throw GeminiException('Текст лекции пуст — нечего разбирать.');
    }

    final provider = settings.provider;
    // Свою модель отправляем явно; иначе модель выбирает воркер
    // (GEMINI_MODEL или встроенная).
    final defaultModel = SettingsStore.defaultModelFor(provider);
    final String? model = settings.model.trim().isNotEmpty
        ? settings.model.trim()
        : (defaultModel != provider.defaultModel ? defaultModel : null);
    final uri = Uri.parse('${proxy.replaceAll(RegExp(r'/+$'), '')}/');
    final imagesPayload = [
      for (final img in validImages)
        {
          'mimeType': img.imageMimeType,
          'data': base64Encode(img.imageBytes!),
        },
    ];

    Future<http.Response> send(Map<String, dynamic> upBody) => http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'provider': provider.id,
            if (model != null) 'model': model,
            'body': upBody,
            // Страницы фото в порядке списка — воркер вставит их
            // в upstream-запрос с подписями «Страница i из N».
            'images': imagesPayload,
          }),
        )
        .timeout(aiRequestTimeout);

    String? providerUsed;
    String? modelUsed;

    // Один запрос через воркер: повтор без tools при 400/429 и
    // MALFORMED_FUNCTION_CALL, автоповтор при временных сбоях прокси/сети.
    // Возвращает сырое тело ответа (200).
    Future<String> request(
      String prompt, {
      required bool googleSearch,
    }) async {
      final upstreamBody = <String, dynamic>{
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': prompt},
            ]
          }
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'temperature': 0.7,
          'maxOutputTokens': 16384,
        },
      };
      if (googleSearch) {
        upstreamBody['tools'] = [
          {'google_search': <String, dynamic>{}}
        ];
      }

      var currentUpstream = upstreamBody;
      var retries = 0;
      while (true) {
        http.Response resp;
        try {
          resp = await send(currentUpstream);
        } on TimeoutException {
          if (retries < GeminiService.maxTransientRetries) {
            await Future.delayed(
                GeminiService.transientRetryDelays[retries++]);
            continue;
          }
          throw GeminiException(
              'Сервер не ответил вовремя (${aiRequestTimeout.inSeconds} сек). '
              'Возможно, лекция слишком большая — попробуйте файл покороче.',
              isNetwork: true);
        } on http.ClientException catch (e) {
          if (retries < GeminiService.maxTransientRetries) {
            await Future.delayed(
                GeminiService.transientRetryDelays[retries++]);
            continue;
          }
          throw GeminiException('Ошибка соединения: ${e.message}. '
              'Проверьте интернет и попробуйте ещё раз.',
              isNetwork: true);
        } catch (e) {
          if (isSocketError(e)) {
            if (retries < GeminiService.maxTransientRetries) {
              await Future.delayed(
                  GeminiService.transientRetryDelays[retries++]);
              continue;
            }
            throw GeminiException(
                'Нет соединения с интернетом. Проверьте сеть и попробуйте '
                'ещё раз.',
                isNetwork: true);
          }
          throw GeminiException('Ошибка соединения с прокси: $e',
              isNetwork: true);
        }

        // Если ключ/тариф Gemini не поддерживает Google Search (400/429) или
        // модель не смогла совместить поиск с JSON-ответом
        // (MALFORMED_FUNCTION_CALL), делаем один повтор без tools.
        if (currentUpstream.containsKey('tools') &&
            (resp.statusCode == 400 ||
                resp.statusCode == 429 ||
                GeminiService.isMalformedFunctionCall(resp.body))) {
          currentUpstream = Map.of(currentUpstream)..remove('tools');
          continue;
        }

        // Временный сбой Cloudflare/прокси (502/503/504/520/522/524, 429) —
        // повторяем с паузой, чтобы длинная генерация не падала сразу.
        if (GeminiService.isTransientStatus(resp.statusCode) &&
            retries < GeminiService.maxTransientRetries) {
          await Future.delayed(GeminiService.transientRetryDelays[retries++]);
          continue;
        }

        Map<String, dynamic>? data;
        try {
          final decoded = jsonDecode(resp.body);
          if (decoded is Map<String, dynamic>) data = decoded;
        } catch (_) {}
        final code = data?['code']?.toString();
        final alternatives = [
          for (final a in (data?['alternatives'] as List?) ?? const []) '$a',
        ];

        if (resp.statusCode != 200) {
          if (resp.statusCode == 429 ||
              code == 'RATE_LIMIT' ||
              resp.body.contains('RESOURCE_EXHAUSTED')) {
            throw GeminiService.rateLimitMessage(
                statusCode: resp.statusCode,
                body: resp.body,
                retryAfter: resp.headers['retry-after'] ??
                    data?['retry_after']?.toString(),
                apiName: '${provider.label} API',
                alternatives: alternatives);
          }
          if (code == 'PROVIDER_NOT_CONFIGURED') {
            throw GeminiException(
                '${provider.label} сейчас недоступен на сервере Konsvy.',
                isUnavailable: true,
                alternatives: alternatives);
          }
          final err = data?['error'];
          final detail = (err is Map
                  ? (err['message'] ?? err['status'] ?? '')
                  : (err ?? data?['message'] ?? ''))
              .toString()
              .trim();
          if (detail.isNotEmpty) {
            // Реальная причина от воркера или Gemini понятнее общего текста.
            throw GeminiException(detail);
          }
          throw GeminiException(
              'Ошибка прокси-сервера (${resp.statusCode}). Попробуйте позже.');
        }

        providerUsed = data?['provider_used']?.toString() ??
            resp.headers['x-provider-used'];
        modelUsed = data?['model_used']?.toString();
        return resp.body;
      }
    }

    final cleanTopic = topic.trim();
    final style = settings.explainStyle;
    LectureResult result;
    // Подробная лекция по теме — порциями: план → карточки (3–4 за запрос) →
    // тест. Одиночный запрос дольше ~100 с обрывается на Cloudflare.
    if (cleanTopic.isNotEmpty && isDetailedTopic(quizCount, style)) {
      onStage?.call('Составляем план…');
      final plan = GeminiService.parseTopicPlanBody(await request(
        buildTopicPlanPrompt(
          topic: cleanTopic,
          quizCount: quizCount,
          style: style,
          notes: notes,
          grounding: googleSearch,
        ),
        googleSearch: googleSearch,
      ));

      final batches = chunkEvenly(plan.cardTitles);
      final cards = <SummaryCard>[];
      final sources = <String>[];
      for (var i = 0; i < batches.length; i++) {
        onStage?.call('Пишем карточки (${i + 1}/${batches.length})…');
        final part = GeminiService.parseResponseBody(await request(
          buildTopicCardsBatchPrompt(
            topic: cleanTopic,
            lectureTitle: plan.title,
            cardTitles: batches[i],
            style: style,
            notes: notes,
            grounding: googleSearch,
          ),
          googleSearch: googleSearch,
        ));
        cards.addAll(part.cards);
        sources.addAll(part.sources);
      }

      onStage?.call('Готовим тест…');
      final quizResult = GeminiService.parseResponseBody(await request(
        buildTopicQuizPrompt(
          topic: cleanTopic,
          cards: cards,
          quizCount: quizCount,
          style: style,
          notes: notes,
          grounding: googleSearch,
        ),
        googleSearch: googleSearch,
      ));

      result = LectureResult(
        title: plan.title,
        cards: cards,
        quiz: quizResult.quiz,
        sources: [...sources, ...quizResult.sources],
      );
    } else {
      result = GeminiService.parseResponseBody(await request(
        buildAnalysisPrompt(
          sourceName: sourceName,
          lectureText: lectureText,
          quizCount: quizCount,
          style: style,
          topic: topic,
          imageSource: hasImage,
          grounding: googleSearch,
          notes: notes,
        ),
        googleSearch: googleSearch,
      ));
    }

    return result.withProvider(providerUsed ?? provider.id, modelUsed ?? model);
  }
}
