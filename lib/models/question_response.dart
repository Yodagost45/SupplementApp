/// One answer to one question, in the shape Firestore should store it.
///
/// Answers used to be plain strings. Ranking needs an ordered array and Number
/// needs a value together with the unit that was on screen when it was given,
/// and flattening either into a string loses the thing that makes it an answer:
/// a ranking without its order is just a set, and "180" without "cm" is a
/// number that could mean two very different heights.
class QuestionResponse {
  const QuestionResponse._(this.value, [this.unit]);

  /// Nothing answered yet.
  static const empty = QuestionResponse._(null);

  /// Radio, Multiple choice, Text input, Slider and Date all store text.
  const QuestionResponse.text(String value) : this._(value);

  /// Ranking, ordered most preferred first.
  QuestionResponse.ranking(List<String> order) : this._(List<String>.unmodifiable(order));

  /// Number, optionally with the unit that was displayed when it was given.
  ///
  /// The unit is stored rather than normalised because the toggle only changes
  /// the label — there is no conversion — so when there is a unit it is the
  /// only thing that makes the number mean anything. A question with no
  /// `unit_types` is a plain number and passes null.
  const QuestionResponse.number(num value, [String? unit]) : this._(value, unit);

  /// `String`, `List<String>` or `num`. Written to Firestore as-is.
  final Object? value;

  /// Only set for [QuestionResponse.number].
  final String? unit;

  bool get isAnswered => switch (value) {
        null => false,
        final String text => text.trim().isNotEmpty,
        final List<Object?> list => list.isNotEmpty,
        _ => true,
      };

  /// The ordered options, or null when this is not a ranking.
  List<String>? get order => value is List<String> ? value! as List<String> : null;

  /// A flat rendering of the *value alone*, for the parts of the pipeline that
  /// still work in text.
  ///
  /// Deliberately excludes [unit]: the unit travels as its own field, and
  /// including it here too produced "180 cm cm" once both were rendered.
  String get asText => switch (value) {
        null => '',
        final List<String> list => list.join(', '),
        _ => '$value',
      };

  /// Value and unit together, for showing back to the user.
  String get display => unit == null || unit!.isEmpty ? asText : '$asText $unit';

  @override
  String toString() => 'QuestionResponse($asText)';
}
