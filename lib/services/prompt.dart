import 'dart:math' as math;

import '../models.dart';
import '../storage.dart';
import 'file_parser.dart';

/// Стиль объяснения → инструкция для промпта.
String _styleInstruction(ExplainStyle style) {
  switch (style) {
    case ExplainStyle.simple:
      return 'Подавай материал точно и академично, но доступно: профильная '
          'терминология, строгие формулировки, короткие аналогии для '
          'иллюстрации.';
    case ExplainStyle.brief:
      return 'Будь максимально краток и точен: только факты, точные '
          'определения и суть, без воды и рассуждений.';
    case ExplainStyle.exam:
      return 'Объясняй подробно, строго и академично, как для подготовки '
          'к экзамену: точные формулировки, профильная терминология, '
          'важные нюансы и типичные ошибки.';
  }
}

/// Ориентировочное число карточек по объёму текста.
int targetCardCount(int textLength) {
  if (textLength < 8000) return 8;
  if (textLength < 20000) return 12;
  if (textLength < 45000) return 16;
  return 20;
}

/// Карточек для темы: материала нет, объём задаём от числа вопросов теста.
/// Для подробного режима (10/15 вопросов) карточек больше, чтобы лекция
/// получилась полной.
int targetTopicCardCount(int quizCount) {
  if (quizCount <= 5) return 6;
  if (quizCount <= 10) return 9;
  return 12;
}

/// Подробный режим «по теме»: 10/15 вопросов или стиль «экзамен».
/// Для него лекция генерируется в два шага (карточки → тест).
bool isDetailedTopic(int quizCount, ExplainStyle style) =>
    quizCount > 5 || style == ExplainStyle.exam;

/// Пожелания пользователя из поля «Уточнения» — приоритетнее общих правил.
String _notesBlock(String notes) {
  final clean = notes.trim();
  if (clean.isEmpty) return '';
  return '''

Пожелания пользователя (учти в первую очередь, если они не противоречат
формату JSON и достоверности материала):
$clean''';
}

/// Правила качества теста: правдоподобные дистракторы, глубина вопросов
/// и равномерное распределение правильного ответа по позициям.
const _quizQualityRules = '''- Варианты ответа в quiz:
  - Неправильные варианты — правдоподобные дистракторы: близкие по теме,
    длине и стилю к правильному ответу. Никаких абсурдных вариантов.
  - Правильный ответ не должен быть самым длинным или выделяться
    формулировкой среди остальных.
  - Вопросы — на понимание: причинно-следственные связи, сравнение,
    применение, даты и термины, а не дословные цитаты из первого
    предложения.
  - Правильный ответ распределяй равномерно по позициям A/B/C/D
    (correct_index 0..3), без перекоса в одну позицию.''';

/// Контракт первого шага двухшаговой генерации (только теория).
const _cardsContract = '''Ответь СТРОГО валидным JSON без markdown и пояснений, в формате:
{
  "title": "Краткое название темы",
  "summary_cards": [
    {
      "topic": "Заголовок карточки",
      "explanation": "Понятное и интересное объяснение с примером",
      "takeaway": "Главная мысль в 1 предложении"
    }
  ]
}''';

/// Контракт второго шага двухшаговой генерации (только тест).
const _quizContract = '''Ответь СТРОГО валидным JSON без markdown и пояснений, в формате:
{
  "quiz": [
    {
      "question": "Вопрос",
      "options": ["Вариант 1", "Вариант 2", "Вариант 3", "Вариант 4"],
      "correct_index": 0,
      "explanation": "Почему этот ответ правильный"
    }
  ]
}''';

/// Контракт ответа — одинаковый для готового материала и для темы.
const _jsonContract = '''Ответь СТРОГО валидным JSON без markdown и пояснений, в формате:
{
  "title": "Краткое название темы",
  "summary_cards": [
    {
      "topic": "Заголовок карточки",
      "explanation": "Понятное и интересное объяснение с примером",
      "takeaway": "Главная мысль в 1 предложении"
    }
  ],
  "quiz": [
    {
      "question": "Вопрос",
      "options": ["Вариант 1", "Вариант 2", "Вариант 3", "Вариант 4"],
      "correct_index": 0,
      "explanation": "Почему этот ответ правильный"
    }
  ]
}''';

/// Объём лекции по теме: подробный или короткий.
String _topicScope(bool detailed) => detailed
    ? 'Составь по этой теме полную, но структурированную лекцию: ключевые '
        'определения, основные идеи и связи между ними, важные факты и даты, '
        '1–2 примера. Студент должен понять тему, не читая ничего другого.'
    : 'Составь по этой теме компактную, но самодостаточную лекцию: ключевые '
        'определения, основные идеи и связи между ними, 1–2 примера. Студент '
        'должен понять тему, не читая ничего другого.';

/// Требование к объёму карточек: развёрнуто или лаконично.
String _topicVolumeRule(bool detailed) => detailed
    ? '- Раскрывай каждую карточку развёрнуто и структурно: ключевые факты, '
        'даты, формулы, примеры, связи с другими понятиями и короткие '
        'пояснения «почему это важно». Пиши без «воды» и повторов, но лекция '
        'должна быть полной и полезной — не сокращай её ради краткости.'
    : '- Пиши лаконично: в каждой карточке 2–4 коротких предложения или '
        '3–5 пунктов — только суть, без вступлений, повторов и «воды». '
        'Ответ должен укладываться в ~15–25 секунд генерации.';

/// Промпт для режима «по теме»: модель сама пишет материал, а затем
/// раскладывает его в те же карточки и тест, что и при разборе конспекта.
String buildTopicPrompt({
  required String topic,
  required int quizCount,
  required ExplainStyle style,
  bool grounding = false,
  String notes = '',
}) {
  final cardCount = targetTopicCardCount(quizCount);
  final detailed = isDetailedTopic(quizCount, style);
  final scope = _topicScope(detailed);
  final volumeRule = _topicVolumeRule(detailed);
  return '''Ты — преподаватель, который готовит учебный материал для первокурсников.

Тема: "$topic".

Задача:
1. $scope
2. ${_styleInstruction(style)}
3. Ничего не выдумывай: если не уверен в точной цифре, дате или
   формулировке — дай общепринятую трактовку без конкретных чисел.
4. Разбей материал на карточки теории: одна карточка — одно понятие,
   не смешивай разные темы в одной.
5. В конце составь проверочный тест на понимание ровно из $quizCount вопросов.

$_jsonContract

Требования:
- Ориентировочно $cardCount карточек теории (допустимо ±2 в зависимости
  от объёма темы).
$volumeRule
- Ровно $quizCount вопросов в quiz, у каждого ровно 4 варианта ответа.
- correct_index — целое число от 0 до 3.
$_quizQualityRules
- Все тексты на русском языке.${grounding ? '''

Дополнительно: у тебя включена проверка фактов через Google Search.
Проверяй определения, даты, формулы и числовые значения с помощью
Google Search и бери оттуда достоверные данные.''' : ''}${_notesBlock(notes)}''';
}

/// Шаг 1 двухшаговой генерации (подробная тема): только теория, без теста.
String buildTopicCardsPrompt({
  required String topic,
  required int quizCount,
  required ExplainStyle style,
  String notes = '',
  bool grounding = false,
}) {
  final cardCount = targetTopicCardCount(quizCount);
  final detailed = isDetailedTopic(quizCount, style);
  return '''Ты — преподаватель, который готовит учебный материал для первокурсников.

Тема: "$topic".

Задача (шаг 1 из 2 — только теория, тест будет отдельным запросом):
1. ${_topicScope(detailed)}
2. ${_styleInstruction(style)}
3. Ничего не выдумывай: если не уверен в точной цифре, дате или
   формулировке — дай общепринятую трактовку без конкретных чисел.
4. Разбей материал на карточки теории: одна карточка — одно понятие,
   не смешивай разные темы в одной.

$_cardsContract

Требования:
- Ориентировочно $cardCount карточек теории (допустимо ±2 в зависимости
  от объёма темы).
${_topicVolumeRule(detailed)}
- На этом шаге НЕ составляй тест: верни только title и summary_cards.
- Все тексты на русском языке.${grounding ? '''

Дополнительно: у тебя включена проверка фактов через Google Search.
Проверяй определения, даты, формулы и числовые значения с помощью
Google Search и бери оттуда достоверные данные.''' : ''}${_notesBlock(notes)}''';
}

/// Шаг 2 двухшаговой генерации: тест строго по готовым карточкам.
String buildTopicQuizPrompt({
  required String topic,
  required List<SummaryCard> cards,
  required int quizCount,
  required ExplainStyle style,
  String notes = '',
  bool grounding = false,
}) {
  final material = StringBuffer();
  for (final card in cards) {
    material.writeln('- ${card.topic}: ${card.explanation} ${card.takeaway}');
  }
  return '''Ты — преподаватель, который готовит проверочный тест по готовой лекции.

Тема: "$topic".

Материал лекции (опирайся ТОЛЬКО на него):
$material
Задача (шаг 2 из 2 — только тест):
1. Составь ровно $quizCount вопросов на понимание материала выше.
2. ${_styleInstruction(style)}
3. Вопросы должны проверять именно эти карточки, а не общие знания по теме.

$_quizContract

Требования:
- Ровно $quizCount вопросов, у каждого ровно 4 варианта ответа.
- correct_index — целое число от 0 до 3.
$_quizQualityRules
- Все тексты на русском языке.${grounding ? '''

Дополнительно: у тебя включена проверка фактов через Google Search —
сверяй термины и даты из материала.''' : ''}${_notesBlock(notes)}''';
}

/// Промпт разбора: по теме (если она задана) или по готовому материалу.
String buildAnalysisPrompt({
  required String sourceName,
  required String lectureText,
  required int quizCount,
  required ExplainStyle style,
  String topic = '',
  bool imageSource = false,
  bool grounding = false,
  String notes = '',
}) {
  final cleanTopic = topic.trim();
  if (cleanTopic.isNotEmpty) {
    return buildTopicPrompt(
      topic: cleanTopic,
      quizCount: quizCount,
      style: style,
      grounding: grounding,
      notes: notes,
    );
  }
  return buildLecturePrompt(
    sourceName: sourceName,
    lectureText: lectureText,
    quizCount: quizCount,
    style: style,
    imageSource: imageSource,
    grounding: grounding,
  );
}

/// Общий промпт для обоих провайдеров.
/// [imageSource] — true, когда лекция передана фотографиями страниц
/// (inline_data): тогда текст на изображениях читает сама модель (OCR).
String buildLecturePrompt({
  required String sourceName,
  required String lectureText,
  required int quizCount,
  required ExplainStyle style,
  bool imageSource = false,
  bool grounding = false,
}) {
  final truncatedNote = lectureText.length >= maxTextLength
      ? '\n\n(Текст обрезан до первых $maxTextLength символов.)'
      : '';
  final cardCount =
      targetCardCount(math.max(lectureText.length, imageSource ? 8000 : 0));
  final extraText = lectureText.trim().isEmpty
      ? ''
      : '\n\nДополнительный текст к изображению:\n"""\n$lectureText\n"""';
  final sourceBlock = imageSource
      ? '''Тебе переданы фотографии страниц лекции строго по порядку
(Страница 1, Страница 2 и т.д.). Читай весь текст последовательно,
сохраняя связь между страницами.

Внимательно прочитай весь текст с изображений (печатный или
рукописный). Если какое-то слово или фрагмент неразборчивы, восстанови
наиболее вероятный вариант по смыслу и контексту лекции — не пропускай
и не оставляй пустое место, а сомнительные восстановленные
слова/фрагменты помечай знаком [?] (например: `хлорофилл [?]`).$extraText'''
      : '''Ниже — текст лекции/конспекта:
"""
$lectureText
"""''';
  return '''Ты — ассистент, который помогает первокурсникам быстро и точно осваивать учебный материал.

Источник: "$sourceName".$truncatedNote

$sourceBlock

Задача:
1. Выдели САМУЮ ВАЖНУЮ теорию без воды — то, что реально нужно знать и понимать.
2. ${_styleInstruction(style)}
3. Пиши в академическом стиле: точные формулировки, профильная
   терминология (с краткими пояснениями при первом упоминании),
   строгие определения — без фактических ошибок.
4. В конце составь проверочный тест на понимание ровно из $quizCount вопросов.

$_jsonContract

Требования:
- Ориентировочно $cardCount карточек теории (допустимо ±2 в зависимости от плотности материала — для длинных лекций карточек должно быть больше).
- Каждая карточка — отдельный подтема/понятие, не смешивай разные темы в одной.
- Ровно $quizCount вопросов в quiz, у каждого ровно 4 варианта ответа.
- correct_index — целое число от 0 до 3.
$_quizQualityRules
- Все тексты на русском языке.${grounding ? '''

Дополнительно: у тебя включена проверка фактов через Google Search.
Проверяй ключевые факты, термины, даты, формулы и определения с помощью
Google Search. Сохраняй структуру и смысл исходного конспекта, но если
обнаружена фактическая ошибка или нечитаемое слово [?], исправь/дополни
его достоверными данными и явно пометь (например: «⚠️ Проверка: ...»).
Если в исходнике всё верно — ничего не искажай.''' : ''}''';
}
