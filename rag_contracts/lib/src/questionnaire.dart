/// The question types the questionnaire screen can render.
///
/// [wireName] is the exact `question_type` string stored in Firestore, so a
/// question written by the editor is read back by the same switch that renders
/// hand-made ones.
enum QuestionType {
  radio('Radio'),
  multipleChoice('Multiple choice'),
  textInput('Text input'),
  slider('Slider'),
  date('Date'),
  ranking('Ranking'),
  number('Number');

  const QuestionType(this.wireName);

  final String wireName;

  /// Null for anything unrecognised. Deliberately not a fallback type: silently
  /// turning an unknown question into a text input would hide a malformed
  /// document, and saving it from the editor would then overwrite it.
  static QuestionType? parse(String? value) {
    for (final type in values) {
      if (type.wireName == value) return type;
    }
    return null;
  }

  /// Types answered by picking from, or ordering, a fixed list of choices.
  bool get usesAnswerArray =>
      this == radio || this == multipleChoice || this == ranking;
}

/// Number questions offer zero, one or two units; more has no agreed
/// presentation on the questionnaire screen.
const kMaxUnitTypes = 2;

/// A question as stored in its own Firestore document.
///
/// On the wire the fields use the Firestore document's own snake_case names
/// rather than this package's usual camelCase: the backend writes
/// [toDocument] straight into the document, and one set of names is one less
/// mapping to drift.
class QuestionDefinition {
  const QuestionDefinition({
    this.path,
    required this.type,
    required this.question,
    this.answerArray = const [],
    this.leftText,
    this.rightText,
    this.options = const [],
    this.unitTypes = const [],
  });

  /// The question's document path, e.g. `questionaire_questions/abc123`. Null for a
  /// question that has not been saved yet.
  ///
  /// Answers in `questionaire_results` refer to the question by this
  /// document's id, so an edited question keeps its path for as long as it
  /// exists.
  final String? path;

  final QuestionType type;
  final String question;

  /// Radio, Multiple choice and Ranking.
  final List<String> answerArray;

  /// Slider scale ends. Optional when [options] gives the scale.
  final String? leftText;
  final String? rightText;

  /// Slider: an ordered scale, one stop per entry. Empty for a 0–100 slider.
  final List<String> options;

  /// Number: zero, one or two units such as `cm` and `in`.
  final List<String> unitTypes;

  /// The document id: the last segment of [path].
  String? get id => path?.split('/').last;

  /// The Firestore fields for this question, holding **only** the fields its
  /// type uses, trimmed, with blank entries dropped.
  ///
  /// Only the relevant fields, so changing a question from Radio to Slider
  /// does not leave a stale `answer_array` behind for a reader to trip over.
  Map<String, dynamic> toDocument() {
    final leftText = _trimmedOrNull(this.leftText);
    final rightText = _trimmedOrNull(this.rightText);
    return {
      'question': question.trim(),
      'question_type': type.wireName,
      if (type.usesAnswerArray) 'answer_array': _clean(answerArray),
      if (type == QuestionType.slider) ...{
        'left_text': ?leftText,
        'right_text': ?rightText,
        if (_clean(options).isNotEmpty) 'options': _clean(options),
      },
      if (type == QuestionType.number && _clean(unitTypes).isNotEmpty)
        'unit_types': _clean(unitTypes),
    };
  }

  /// What is wrong with this question, in words an admin can act on. Empty
  /// when it is ready to save.
  ///
  /// These mirror what the questionnaire screen can render: a question that
  /// passes here never shows up as "Invalid question type." to a user.
  List<String> problems() {
    final problems = <String>[];
    if (question.trim().isEmpty) problems.add('The question text is empty.');

    if (type.usesAnswerArray) {
      final answers = _clean(answerArray);
      if (answers.length < 2) {
        problems.add('Add at least two answers.');
      }
      if (answers.toSet().length != answers.length) {
        // Answers are stored as their text, so two identical entries could not
        // be told apart afterwards.
        problems.add('Two answers have the same text.');
      }
    }

    if (type == QuestionType.slider) {
      final options = _clean(this.options);
      final hasBothEnds =
          _trimmedOrNull(leftText) != null && _trimmedOrNull(rightText) != null;
      if (options.length == 1) {
        // A one-stop slider cannot be dragged anywhere.
        problems.add('A slider scale needs at least two options.');
      } else if (options.isEmpty && !hasBothEnds) {
        // A bare 0–100 with no labels is directionless: is 100 good or bad?
        problems.add(
          'Add both a left and a right label, or at least two scale options.',
        );
      }
      if (options.toSet().length != options.length) {
        problems.add('Two scale options have the same text.');
      }
    }

    if (type == QuestionType.number) {
      final units = _clean(unitTypes);
      if (units.length > kMaxUnitTypes) {
        problems.add('A number question can have at most $kMaxUnitTypes units.');
      }
      if (units.toSet().length != units.length) {
        problems.add('Both units are the same.');
      }
    }

    return problems;
  }

  factory QuestionDefinition.fromJson(Map<String, dynamic> json) {
    final rawType = json['question_type'];
    final type = QuestionType.parse(rawType is String ? rawType : null);
    if (type == null) {
      throw FormatException('Unknown question_type "$rawType".');
    }
    return QuestionDefinition(
      path: json['path'] as String?,
      type: type,
      question: json['question'] as String? ?? '',
      answerArray: _strings(json['answer_array']),
      leftText: json['left_text'] as String?,
      rightText: json['right_text'] as String?,
      options: _strings(json['options']),
      unitTypes: _strings(json['unit_types']),
    );
  }

  Map<String, dynamic> toJson() => {
        if (path != null) 'path': path,
        ...toDocument(),
      };

  QuestionDefinition withPath(String path) => QuestionDefinition(
        path: path,
        type: type,
        question: question,
        answerArray: answerArray,
        leftText: leftText,
        rightText: rightText,
        options: options,
        unitTypes: unitTypes,
      );
}

/// The body of `POST /questionnaires` and `PUT /questionnaires/<id>`.
class QuestionnaireDraft {
  const QuestionnaireDraft({required this.title, required this.questions});

  final String title;
  final List<QuestionDefinition> questions;

  /// Every problem with the questionnaire, each question's prefixed with its
  /// position. Empty when it is ready to save.
  List<String> problems() => [
        if (title.trim().isEmpty) 'The questionnaire needs a title.',
        if (questions.isEmpty) 'Add at least one question.',
        for (var i = 0; i < questions.length; i++)
          for (final problem in questions[i].problems())
            'Question ${i + 1}: $problem',
      ];

  factory QuestionnaireDraft.fromJson(Map<String, dynamic> json) =>
      QuestionnaireDraft(
        title: json['title'] as String? ?? '',
        questions: (json['questions'] as List<dynamic>? ?? const [])
            .map((q) => QuestionDefinition.fromJson(q as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'title': title.trim(),
        'questions': [for (final q in questions) q.toJson()],
      };
}

/// One row of `GET /questionnaires`.
class QuestionnaireSummary {
  const QuestionnaireSummary({
    required this.id,
    required this.title,
    required this.questionCount,
  });

  final String id;

  /// Empty when the document has no title.
  final String title;
  final int questionCount;

  factory QuestionnaireSummary.fromJson(Map<String, dynamic> json) =>
      QuestionnaireSummary(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'questionCount': questionCount,
      };
}

/// Response body of `GET /questionnaires`.
class QuestionnaireListResponse {
  const QuestionnaireListResponse({required this.questionnaires});

  final List<QuestionnaireSummary> questionnaires;

  factory QuestionnaireListResponse.fromJson(Map<String, dynamic> json) =>
      QuestionnaireListResponse(
        questionnaires: (json['questionnaires'] as List<dynamic>? ?? const [])
            .map((e) => QuestionnaireSummary.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'questionnaires': [for (final q in questionnaires) q.toJson()],
      };
}

/// A whole questionnaire: the response of `GET`, `POST` and `PUT` on
/// `/questionnaires`, with every question carrying its document [path].
class QuestionnaireDetail {
  const QuestionnaireDetail({
    required this.id,
    required this.title,
    required this.questions,
  });

  final String id;
  final String title;
  final List<QuestionDefinition> questions;

  factory QuestionnaireDetail.fromJson(Map<String, dynamic> json) =>
      QuestionnaireDetail(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        questions: (json['questions'] as List<dynamic>? ?? const [])
            .map((q) => QuestionDefinition.fromJson(q as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'questions': [for (final q in questions) q.toJson()],
      };
}

String? _trimmedOrNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

List<String> _clean(List<String> values) => [
      for (final value in values)
        if (value.trim().isNotEmpty) value.trim(),
    ];

List<String> _strings(Object? value) =>
    value is List ? [for (final v in value) if (v is String) v] : const [];
