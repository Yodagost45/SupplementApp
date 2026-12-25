import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/question_response.dart';

/// Shared with the widgets that already live in home.dart.
const double kQuestionMaxWidth = 400.0;

TextStyle? questionTextStyle(BuildContext context) {
  final base = Theme.of(context).textTheme.titleMedium;
  return base?.copyWith(
    fontWeight: FontWeight.bold,
    fontSize: (base.fontSize ?? 16) + 3,
  );
}

/// Question text, laid out the way every question widget lays it out.
class QuestionPrompt extends StatelessWidget {
  const QuestionPrompt({super.key, required this.question});

  final String question;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Text(
        question,
        textAlign: TextAlign.center,
        style: questionTextStyle(context),
      ),
    );
  }
}

/// The column every question widget sits in.
class QuestionFrame extends StatelessWidget {
  const QuestionFrame({super.key, required this.question, required this.children});

  final String question;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [QuestionPrompt(question: question), ...children],
        ),
      ),
    );
  }
}

/// Formats a date the way answers are stored: `YYYY/MM/DD`.
String formatAnswerDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/'
    '${date.day.toString().padLeft(2, '0')}';

/// Reads a date stored by [formatAnswerDate]. Null if it isn't one.
DateTime? parseAnswerDate(String text) {
  final match = RegExp(r'^(\d{4})/(\d{2})/(\d{2})$').firstMatch(text.trim());
  if (match == null) return null;
  final [year, month, day] = [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
  final date = DateTime(year, month, day);
  // DateTime rolls 2020/02/31 over into March rather than rejecting it.
  return date.month == month && date.day == day ? date : null;
}

/// Hands a restored answer back to the parent once the first frame is built.
///
/// A question shown with a previously saved answer must count as answered,
/// but only for what the widget could actually restore: an option that has
/// since been removed shows nothing, so it must not be reported either.
/// Reported after the frame because the parent may be mid-build.
void reportRestored(State state, ValueChanged<QuestionResponse> report, QuestionResponse response) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (state.mounted) report(response);
  });
}

/// `question_type: "Date"` — a single date, stored as `YYYY/MM/DD`.
///
/// A picker rather than a text field: a typed date needs parsing, locale
/// guessing (is 03/04 March or April?) and validation, none of which adds
/// anything for the user.
class DateQuestionWidget extends StatefulWidget {
  const DateQuestionWidget({
    super.key,
    required this.question,
    required this.onAnswerChanged,
    this.firstDate,
    this.lastDate,
    this.initialAnswer,
  });

  final String question;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// A previously saved answer to show, if any.
  final QuestionResponse? initialAnswer;
  final DateTime? firstDate;
  final DateTime? lastDate;

  @override
  State<DateQuestionWidget> createState() => _DateQuestionWidgetState();
}

class _DateQuestionWidgetState extends State<DateQuestionWidget> {
  DateTime? _selected;

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer?.value;
    final date = saved is String ? parseAnswerDate(saved) : null;
    if (date != null) {
      _selected = date;
      reportRestored(this, widget.onAnswerChanged, QuestionResponse.text(formatAnswerDate(date)));
    }
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    // Wide enough for a date of birth, which is the obvious use.
    final first = widget.firstDate ?? DateTime(now.year - 120);
    final last = widget.lastDate ?? now;

    // showDatePicker asserts if the initial date falls outside the range, so
    // the preferred starting point is clamped rather than passed through — a
    // question with a narrow range would otherwise crash on open.
    final preferred = _selected ?? DateTime(now.year - 30, now.month, now.day);
    final initial = preferred.isBefore(first)
        ? first
        : preferred.isAfter(last)
            ? last
            : preferred;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
      initialEntryMode: DatePickerEntryMode.calendar,
      helpText: 'Select a date',
    );
    if (picked == null) return;

    setState(() => _selected = picked);
    widget.onAnswerChanged(QuestionResponse.text(formatAnswerDate(picked)));
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    return QuestionFrame(
      question: widget.question,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.calendar_today, size: 18),
              label: Text(
                selected == null ? 'Choose a date' : formatAnswerDate(selected),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: selected == null ? FontWeight.normal : FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// `question_type: "Ranking"` — drag the options into preferred order.
///
/// Reports its starting order as soon as it is built. Unlike a slider's hidden
/// midpoint, the order here is fully visible, so leaving it alone is a real
/// choice the user can see and accept. The quiz page counts that order as an
/// answer only once the question has been on screen.
class RankingQuestionWidget extends StatefulWidget {
  const RankingQuestionWidget({
    super.key,
    required this.question,
    required this.answer_array,
    required this.onAnswerChanged,
    this.initialAnswer,
  });

  final String question;
  final List<String> answer_array;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// A previously saved order. Used only if it holds exactly the current
  /// options; otherwise the options have changed and the default order shows.
  final QuestionResponse? initialAnswer;

  /// The saved order, or null when it does not hold exactly [options].
  static List<String>? restoredOrder(QuestionResponse? answer, List<String> options) {
    final saved = answer?.order;
    if (saved == null || saved.length != options.length) return null;
    return saved.toSet().containsAll(options) ? [...saved] : null;
  }

  @override
  State<RankingQuestionWidget> createState() => _RankingQuestionWidgetState();
}

class _RankingQuestionWidgetState extends State<RankingQuestionWidget> {
  late final List<String> _order =
      RankingQuestionWidget.restoredOrder(widget.initialAnswer, widget.answer_array) ??
      [...widget.answer_array];

  @override
  void initState() {
    super.initState();
    // Report the starting order immediately so there is an answer to count
    // even if the user agrees with how it arrived.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAnswerChanged(QuestionResponse.ranking(_order));
    });
  }

  void _reorder(int oldIndex, int newIndex) {
    setState(() {
      // ReorderableListView reports the insertion index before the removal,
      // so dragging downwards is off by one without this.
      if (newIndex > oldIndex) newIndex -= 1;
      _order.insert(newIndex, _order.removeAt(oldIndex));
    });
    widget.onAnswerChanged(QuestionResponse.ranking(_order));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return QuestionFrame(
      question: widget.question,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Drag to order — most important at the top',
            style: TextStyle(fontSize: 12, color: scheme.outline),
          ),
        ),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          onReorder: _reorder,
          children: [
            for (var i = 0; i < _order.length; i++)
              Card(
                key: ValueKey(_order[i]),
                margin: const EdgeInsets.symmetric(vertical: 3),
                child: ListTile(
                  dense: true,
                  leading: CircleAvatar(
                    radius: 13,
                    backgroundColor: scheme.primaryContainer,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  title: Text(_order[i]),
                  // An explicit handle, so the whole row is not a drag target
                  // on touch — that fights the page scroll.
                  trailing: ReorderableDragStartListener(
                    index: i,
                    child: const Icon(Icons.drag_handle),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// `question_type: "Number"` — a number, optionally with a unit.
///
/// `unit_types` on the question document decides how the unit is presented:
/// absent or empty gives a plain number, one label shows that unit with no
/// toggle, and two gives a toggle between them. The toggle changes only which
/// label is shown — nothing is converted — which is why the displayed unit is
/// stored alongside the value.
class NumberQuestionWidget extends StatefulWidget {
  const NumberQuestionWidget({
    super.key,
    required this.question,
    required this.onAnswerChanged,
    this.unit_types = const [],
    this.initialAnswer,
  });

  final String question;

  /// A previously saved answer to show, if any.
  final QuestionResponse? initialAnswer;

  /// Zero, one or two labels. More than two is rejected by the dispatch.
  final List<String> unit_types;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  @override
  State<NumberQuestionWidget> createState() => _NumberQuestionWidgetState();
}

class _NumberQuestionWidgetState extends State<NumberQuestionWidget> {
  final TextEditingController _controller = TextEditingController();

  /// Null when the question carries no units at all.
  late String? _unit = widget.unit_types.isEmpty ? null : widget.unit_types.first;
  String? _error;

  /// Only a choice between two is worth a control; one unit is just a label.
  bool get _hasToggle => widget.unit_types.length > 1;

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer;
    if (saved?.value case final num number) {
      _controller.text = '$number';
      // Keep the saved unit only if the question still offers it.
      if (saved!.unit != null && widget.unit_types.contains(saved.unit)) _unit = saved.unit;
      reportRestored(this, widget.onAnswerChanged, QuestionResponse.number(number, _unit));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _report() {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = null);
      widget.onAnswerChanged(QuestionResponse.empty);
      return;
    }

    final parsed = num.tryParse(raw);
    if (parsed == null) {
      // Report nothing rather than a broken value: an unparseable entry must
      // leave the question unanswered, not store "12abc".
      setState(() => _error = "That isn't a number");
      widget.onAnswerChanged(QuestionResponse.empty);
      return;
    }

    setState(() => _error = null);
    widget.onAnswerChanged(QuestionResponse.number(parsed, _unit));
  }

  void _selectUnit(String unit) {
    if (unit == _unit) return;
    setState(() => _unit = unit);
    // Re-report so the stored unit matches what is on screen right now.
    _report();
  }

  @override
  Widget build(BuildContext context) {
    return QuestionFrame(
      question: widget.question,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  onChanged: (_) => _report(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    hintText: 'Enter a number',
                    errorText: _error,
                    // Null renders no suffix at all, which is what a question
                    // with no unit_types should look like.
                    suffixText: _unit,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_hasToggle)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              segments: [
                for (final unit in widget.unit_types)
                  ButtonSegment<String>(value: unit, label: Text(unit)),
              ],
              selected: {_unit!},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => _selectUnit(selection.first),
            ),
          ),
      ],
    );
  }
}

class QuestionWidget extends StatelessWidget {
  QuestionWidget({
    super.key,
    required this.question,
    required this.onAnswerChanged,
    this.initialAnswer,
  });

  final dynamic question;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// The user's last saved answer, shown when the quiz is reopened.
  final QuestionResponse? initialAnswer;

  @override
  Widget build(BuildContext context) {
    if (question != null) {
      String question_text = question!['question'];
      String question_type = question!['question_type'];
      List<String>? answer_array =
          (question['answer_array'] as List?)?.cast<String>();
      String? left_text = question!['left_text'];
      String? right_text = question!['right_text'];

      switch (question_type) {
        case 'Radio':
          if (answer_array != null) {
            return RadioQuestionWidget(
              question: question_text,
              answer_array: answer_array,
              onAnswerChanged: onAnswerChanged,
              initialAnswer: initialAnswer,
            );
          }

        case 'Multiple choice':
          if (answer_array != null) {
            return MultipleChoiceQuestionWidget(
              question: question_text,
              answer_array: answer_array,
              onAnswerChanged: onAnswerChanged,
              initialAnswer: initialAnswer,
            );
          }

        case 'Text input':
          return TextInputQuestionWidget(
            question: question_text,
            onAnswerChanged: onAnswerChanged,
            initialAnswer: initialAnswer,
          );

        case 'Slider':
          final options = (question['options'] as List?)?.cast<String>();
          // A one-stop slider cannot be dragged anywhere, so it is a malformed
          // question rather than a degenerate control.
          final usableOptions = options != null && options.length >= 2;
          if (usableOptions || (left_text != null && right_text != null)) {
            return SliderQuestionWidget(
              question: question_text,
              left_text: left_text,
              right_text: right_text,
              options: usableOptions ? options : null,
              onAnswerChanged: onAnswerChanged,
              initialAnswer: initialAnswer,
            );
          }

        case 'Date':
          return DateQuestionWidget(
            question: question_text,
            onAnswerChanged: onAnswerChanged,
            initialAnswer: initialAnswer,
          );

        case 'Ranking':
          if (answer_array != null && answer_array.isNotEmpty) {
            return RankingQuestionWidget(
              question: question_text,
              answer_array: answer_array,
              onAnswerChanged: onAnswerChanged,
              initialAnswer: initialAnswer,
            );
          }

        case 'Number':
          final unit_types =
              (question['unit_types'] as List?)?.cast<String>() ?? const <String>[];
          // Zero, one or two. More than two has no agreed presentation, so it
          // is a malformed question rather than a toggle with five segments.
          if (unit_types.length <= 2) {
            return NumberQuestionWidget(
              question: question_text,
              unit_types: unit_types,
              onAnswerChanged: onAnswerChanged,
              initialAnswer: initialAnswer,
            );
          }
      }
    }

    print('Error: invalid question type.');
    return Scaffold(appBar: AppBar(title: Text('Invalid question type.')));
  }
}

class RadioQuestionWidget extends StatefulWidget {
  RadioQuestionWidget({
    super.key,
    required this.question,
    required this.answer_array,
    required this.onAnswerChanged,
    this.initialAnswer,
  });

  final String question;
  final List<String> answer_array;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// A previously saved answer, shown if it is still one of the options.
  final QuestionResponse? initialAnswer;

  @override
  State<RadioQuestionWidget> createState() => _RadioQuestionWidgetState();
}

class _RadioQuestionWidgetState extends State<RadioQuestionWidget> {
  String? _selected;

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer?.value;
    if (saved is String && widget.answer_array.contains(saved)) {
      _selected = saved;
      reportRestored(this, widget.onAnswerChanged, QuestionResponse.text(saved));
    }
  }

  void _selectOption(String? option) {
    if (option == _selected) return;
    setState(() {
      _selected = option;
    });
    widget.onAnswerChanged(
      option == null ? QuestionResponse.empty : QuestionResponse.text(option),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.question,
                textAlign: TextAlign.center,
                style: questionTextStyle(context),
              ),
            ),
            ...widget.answer_array.map((option) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectOption(option),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Radio<String>(
                        value: option,
                        groupValue: _selected,
                        splashRadius: 0,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                        onChanged: _selectOption,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(option, textAlign: TextAlign.center),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class MultipleChoiceQuestionWidget extends StatefulWidget {
  MultipleChoiceQuestionWidget({
    super.key,
    required this.question,
    required this.answer_array,
    required this.onAnswerChanged,
    this.initialAnswer,
  });

  final String question;
  final List<String> answer_array;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// A previously saved answer: the chosen options joined with `; `. Options
  /// that no longer exist are dropped.
  final QuestionResponse? initialAnswer;

  @override
  State<MultipleChoiceQuestionWidget> createState() =>
      _MultipleChoiceQuestionWidgetState();
}

class _MultipleChoiceQuestionWidgetState
    extends State<MultipleChoiceQuestionWidget> {
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer?.value;
    if (saved is! String) return;
    final chosen = saved.split('; ').toSet();
    // In option order, the same order a fresh selection would have.
    _selected.addAll(widget.answer_array.where(chosen.contains));
    if (_selected.isNotEmpty) {
      reportRestored(this, widget.onAnswerChanged, QuestionResponse.text(_selected.join('; ')));
    }
  }

  void _toggleOption(String option) {
    setState(() {
      if (!_selected.add(option)) {
        _selected.remove(option);
      }
    });
    widget.onAnswerChanged(QuestionResponse.text(_selected.join('; ')));
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.question,
                textAlign: TextAlign.center,
                style: questionTextStyle(context),
              ),
            ),
            ...widget.answer_array.map((option) {
              final isChecked = _selected.contains(option);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _toggleOption(option),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Checkbox(
                        value: isChecked,
                        splashRadius: 0,
                        materialTapTargetSize:
                            MaterialTapTargetSize.shrinkWrap,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.zero,
                        ),
                        onChanged: (_) => _toggleOption(option),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(option, textAlign: TextAlign.center),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class TextInputQuestionWidget extends StatefulWidget {
  TextInputQuestionWidget({
    super.key,
    required this.question,
    required this.onAnswerChanged,
    this.initialAnswer,
  });

  final String question;
  final ValueChanged<QuestionResponse> onAnswerChanged;

  /// A previously saved answer to show, if any.
  final QuestionResponse? initialAnswer;

  @override
  State<TextInputQuestionWidget> createState() =>
      _TextInputQuestionWidgetState();
}

class _TextInputQuestionWidgetState extends State<TextInputQuestionWidget> {
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer;
    if (saved != null && saved.value is String && saved.isAnswered) {
      _controller.text = saved.value! as String;
      reportRestored(this, widget.onAnswerChanged, saved);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                widget.question,
                textAlign: TextAlign.center,
                style: questionTextStyle(context),
              ),
            ),
            TextField(
              controller: _controller,
              onChanged: (value) => widget.onAnswerChanged(QuestionResponse.text(value)),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: 'Type your answer here',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SliderQuestionWidget extends StatefulWidget {
  const SliderQuestionWidget({
    super.key,
    required this.question,
    required this.onAnswerChanged,
    this.left_text,
    this.right_text,
    this.options,
    this.initialAnswer,
  });

  /// A previously saved answer: an option's text, or a number on a plain
  /// slider. Restoring it counts as having moved the handle.
  final QuestionResponse? initialAnswer;

  final String question;

  /// Optional end labels, shown above the track.
  final String? left_text;
  final String? right_text;

  /// An ordered scale. When present the slider has one stop per option and
  /// answers with the option's text; without it the slider runs 0–100 and
  /// answers with the number.
  final List<String>? options;

  final ValueChanged<QuestionResponse> onAnswerChanged;

  @override
  State<SliderQuestionWidget> createState() => _SliderQuestionWidgetState();
}

class _SliderQuestionWidgetState extends State<SliderQuestionWidget> {
  late double _value = _max / 2;

  /// A slider arrives sitting at its midpoint. Reporting that as an answer
  /// would record "neutral" for anyone who simply scrolled past, so the
  /// question stays unanswered until the handle is actually moved.
  bool _touched = false;

  List<String>? get _options => widget.options;

  @override
  void initState() {
    super.initState();
    final saved = widget.initialAnswer?.value;
    if (saved is! String) return;
    final double? position = _options == null
        ? double.tryParse(saved)
        : switch (_options!.indexOf(saved)) { -1 => null, final i => i.toDouble() };
    if (position == null || position < 0 || position > _max) return;
    _value = position.roundToDouble();
    _touched = true;
    reportRestored(this, widget.onAnswerChanged, QuestionResponse.text(_current));
  }

  /// 0–100 for a plain slider, or one stop per option.
  double get _max => _options == null ? 100 : (_options!.length - 1).toDouble();

  /// What the current position says — the option's text, or the number.
  String get _current =>
      _options == null ? '${_value.round()}' : _options![_value.round()];

  void _onChanged(double newValue) {
    setState(() {
      _value = newValue;
      _touched = true;
    });
    widget.onAnswerChanged(QuestionResponse.text(_current));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final left = widget.left_text;
    final right = widget.right_text;

    return QuestionFrame(
      question: widget.question,
      children: [
        if (left != null || right != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: Text(left ?? '', textAlign: TextAlign.left)),
                Flexible(child: Text(right ?? '', textAlign: TextAlign.right)),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Slider(
            value: _value,
            min: 0,
            max: _max,
            // One stop per option, or whole numbers across 0–100.
            divisions: _max.round(),
            // No floating label: the bubble pops up over the end labels and
            // hides them exactly while the handle is being dragged past. The
            // value is shown below the track instead.
            onChanged: _onChanged,
          ),
        ),
        // Below the track, so nothing it renders can cover the scale labels.
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 4),
          child: Text(
            _touched ? _current : '—',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: _touched ? scheme.primary : scheme.outline,
                ),
          ),
        ),
        if (!_touched)
          Text(
            'Drag the slider to answer',
            style: TextStyle(fontSize: 12, color: scheme.outline),
          ),
      ],
    );
  }
}
