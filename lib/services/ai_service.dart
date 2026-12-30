import '../models.dart';
import '../storage.dart';
import 'file_parser.dart';
import 'gemini.dart';
import 'proxy_service.dart';

/// Единая точка входа для разбора лекции.
/// Приоритет: свой ключ → прокси-воркер → встроенный ключ (--dart-define).
class AiService {
  /// [topic] — режим «по теме»: материал по теме пишет сама модель.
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
  }) {
    // 1. Пользовательский ключ — прямой запрос.
    if (settings.apiKey.trim().isNotEmpty) {
      return _direct(settings, settings.apiKey.trim(),
          lectureText: lectureText,
          sourceName: sourceName,
          quizCount: quizCount,
          images: images,
          googleSearch: googleSearch,
          topic: topic,
          notes: notes,
          onStage: onStage);
    }
    // 2. Прокси-воркер — ключ живёт на сервере.
    if (SettingsStore.useProxy(settings)) {
      return ProxyService.analyze(
        settings: settings,
        lectureText: lectureText,
        sourceName: sourceName,
        quizCount: quizCount,
        images: images,
        googleSearch: googleSearch,
        topic: topic,
        notes: notes,
        onStage: onStage,
      );
    }
    // 3. Встроенный ключ из --dart-define.
    return _direct(settings, SettingsStore.effectiveKey(settings),
        lectureText: lectureText,
        sourceName: sourceName,
        quizCount: quizCount,
        images: images,
        googleSearch: googleSearch,
        topic: topic,
        notes: notes,
        onStage: onStage);
  }

  static Future<LectureResult> _direct(
    AppSettings settings,
    String apiKey, {
    required String lectureText,
    required String sourceName,
    required int quizCount,
    required List<ParseResult> images,
    required bool googleSearch,
    required String topic,
    required String notes,
    void Function(String stage)? onStage,
  }) {
    final model = SettingsStore.effectiveModel(settings);
    switch (settings.provider) {
      case AiProvider.gemini:
        return GeminiService.analyze(
          apiKey: apiKey,
          model: model,
          lectureText: lectureText,
          sourceName: sourceName,
          quizCount: quizCount,
          style: settings.explainStyle,
          images: images,
          googleSearch: googleSearch,
          topic: topic,
          notes: notes,
          onStage: onStage,
        );
    }
  }
}
