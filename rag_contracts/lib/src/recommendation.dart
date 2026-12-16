import 'citation.dart';

/// How strongly a supplement is suggested, given the answers and the evidence.
enum Priority {
  high,
  medium,
  low;

  static Priority parse(String? value) => Priority.values.firstWhere(
        (p) => p.name == value,
        orElse: () => Priority.low,
      );
}

/// Strength of the evidence base, as the corpus grades it.
///
/// The documents use a "Tier 1/2/3" scale, so this mirrors their vocabulary
/// rather than inventing a second one that would have to be mapped.
enum EvidenceTier {
  tier1,
  tier2,
  tier3,
  unclear;

  static EvidenceTier parse(String? value) => EvidenceTier.values.firstWhere(
        (t) => t.name == value,
        orElse: () => EvidenceTier.unclear,
      );
}

/// Something the answers raised that the corpus cannot address.
///
/// Split into a label and an explanation because the explanation is worth
/// keeping: "the effective dose exceeds the upper limit, so see a doctor" is
/// exactly the kind of thing that must not be lost to make a card fit. The UI
/// leads with [concern] and shows [detail] underneath.
class NotCoveredItem {
  const NotCoveredItem({required this.concern, this.detail = ''});

  /// A few words naming the gap — "Frequent headaches", not a paragraph.
  final String concern;

  /// One or two sentences on what the documents do and do not say about it.
  final String detail;

  /// Accepts either the object form or a bare string.
  ///
  /// Tolerating the string keeps a newer app from crashing against an older
  /// backend that still sends the flat list.
  static NotCoveredItem parse(Object? value) {
    if (value is String) return NotCoveredItem(concern: value);
    if (value is Map) {
      return NotCoveredItem(
        concern: value['concern']?.toString() ?? '',
        detail: value['detail']?.toString() ?? '',
      );
    }
    return const NotCoveredItem(concern: '');
  }

  Map<String, dynamic> toJson() => {
        'concern': concern,
        'detail': detail,
      };
}

/// One questionnaire question and the user's answer to it.
class QuestionAnswer {
  const QuestionAnswer({
    required this.question,
    required this.questionType,
    required this.answer,
    this.scaleLow,
    this.scaleHigh,
    this.rankedAnswers,
    this.unit,
  });

  final String question;

  /// Mirrors the `question_type` field in Firestore: `Radio`,
  /// `Multiple choice`, `Text input`, `Slider`, `Date`, `Ranking` or `Number`.
  final String questionType;

  /// Flat rendering of the answer. For a ranking this is the order joined with
  /// commas, which is why [rankedAnswers] exists as well.
  final String answer;

  /// Slider end labels. Without these a slider answer is just a number with
  /// no direction — see [describeAnswer].
  final String? scaleLow;
  final String? scaleHigh;

  /// A Ranking answer, most preferred first.
  ///
  /// Kept as a list rather than folded into [answer] because the order *is*
  /// the answer: rendered as a bare comma-separated list it reads as an
  /// unordered set of things the user picked, which is a different claim.
  final List<String>? rankedAnswers;

  /// The unit displayed when a Number answer was given.
  ///
  /// There is no conversion behind the toggle, so this is the only thing that
  /// says whether "180" is a height in centimetres or in inches.
  final String? unit;

  /// The answer rendered so it means something on its own.
  ///
  /// Anything consuming an answer should go through here rather than reading
  /// [answer] directly — each question type has a way of being misread once
  /// its context is stripped:
  ///
  /// - a slider "7" is directionless without its scale ends;
  /// - a ranking read as a list looks like an unordered selection;
  /// - a number without its unit could be either of two very different values.
  String describeAnswer() {
    final ranked = rankedAnswers;
    if (ranked != null && ranked.isNotEmpty) {
      final ordered = [
        for (var i = 0; i < ranked.length; i++) '${i + 1}. ${ranked[i]}',
      ].join('; ');
      return 'ranked most preferred first — $ordered';
    }
    if (unit != null && unit!.isNotEmpty) {
      return '$answer $unit';
    }
    if (questionType == 'Slider' && scaleLow != null && scaleHigh != null) {
      return '$answer on a scale from "$scaleLow" to "$scaleHigh"';
    }
    return answer;
  }

  factory QuestionAnswer.fromJson(Map<String, dynamic> json) => QuestionAnswer(
        question: json['question'] as String? ?? '',
        questionType: json['questionType'] as String? ?? 'Text input',
        answer: json['answer'] as String? ?? '',
        scaleLow: json['scaleLow'] as String?,
        scaleHigh: json['scaleHigh'] as String?,
        rankedAnswers:
            (json['rankedAnswers'] as List<dynamic>?)?.map((e) => '$e').toList(growable: false),
        unit: json['unit'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'question': question,
        'questionType': questionType,
        'answer': answer,
        if (scaleLow != null) 'scaleLow': scaleLow,
        if (scaleHigh != null) 'scaleHigh': scaleHigh,
        if (rankedAnswers != null) 'rankedAnswers': rankedAnswers,
        if (unit != null) 'unit': unit,
      };
}

/// Request body of `POST /recommend`.
class RecommendationRequest {
  const RecommendationRequest({required this.questionnaireId, required this.answers});

  final String questionnaireId;
  final List<QuestionAnswer> answers;

  factory RecommendationRequest.fromJson(Map<String, dynamic> json) => RecommendationRequest(
        questionnaireId: json['questionnaireId'] as String? ?? '',
        answers: (json['answers'] as List<dynamic>? ?? const [])
            .map((e) => QuestionAnswer.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'questionnaireId': questionnaireId,
        'answers': [for (final a in answers) a.toJson()],
      };
}

/// One suggested supplement.
class Recommendation {
  const Recommendation({
    required this.supplement,
    required this.priority,
    required this.rationale,
    required this.evidenceTier,
    this.dose,
    this.cautions = const [],
    this.citations = const [],
  });

  final String supplement;
  final Priority priority;

  /// Why this was suggested, tied to the user's answers.
  final String rationale;

  final EvidenceTier evidenceTier;

  /// Dose as the source states it, units and ranges intact.
  final String? dose;

  final List<String> cautions;
  final List<Citation> citations;

  factory Recommendation.fromJson(Map<String, dynamic> json) => Recommendation(
        supplement: json['supplement'] as String? ?? '',
        priority: Priority.parse(json['priority'] as String?),
        rationale: json['rationale'] as String? ?? '',
        evidenceTier: EvidenceTier.parse(json['evidenceTier'] as String?),
        dose: json['dose'] as String?,
        cautions: (json['cautions'] as List<dynamic>? ?? const []).cast<String>().toList(),
        citations: (json['citations'] as List<dynamic>? ?? const [])
            .map((e) => Citation.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'supplement': supplement,
        'priority': priority.name,
        'rationale': rationale,
        'evidenceTier': evidenceTier.name,
        if (dose != null) 'dose': dose,
        'cautions': cautions,
        'citations': [for (final c in citations) c.toJson()],
      };
}

/// The finished analysis of one questionnaire.
class RecommendationResult {
  const RecommendationResult({
    required this.recommendations,
    required this.summary,
    this.notCovered = const [],
  });

  final List<Recommendation> recommendations;

  /// Short plain-language overview to show above the cards.
  final String summary;

  /// Concerns raised by the answers that the corpus cannot speak to.
  ///
  /// A first-class field rather than a sentence buried in [summary]: in a
  /// health context, "we have nothing on this" is a result the user needs to
  /// see, not a caveat the UI can quietly drop.
  final List<NotCoveredItem> notCovered;

  factory RecommendationResult.fromJson(Map<String, dynamic> json) => RecommendationResult(
        recommendations: (json['recommendations'] as List<dynamic>? ?? const [])
            .map((e) => Recommendation.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
        summary: json['summary'] as String? ?? '',
        notCovered: (json['notCovered'] as List<dynamic>? ?? const [])
            .map(NotCoveredItem.parse)
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'recommendations': [for (final r in recommendations) r.toJson()],
        'summary': summary,
        'notCovered': [for (final item in notCovered) item.toJson()],
      };
}
