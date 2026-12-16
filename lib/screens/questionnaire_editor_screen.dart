import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/rag_api_client.dart';

/// Creates a questionnaire, or edits the one with [questionnaireId].
///
/// Pops with `true` once saved, so the list behind it knows to reload.
///
/// Every rule shown here comes from [QuestionDefinition.problems], which the
/// backend applies too. The screen only decides *when* to show them: not
/// before the first save, so an empty new question is not covered in red.
class QuestionnaireEditorScreen extends StatefulWidget {
  const QuestionnaireEditorScreen({
    super.key,
    required this.api,
    this.questionnaireId,
  });

  /// Borrowed from the screen that pushed this one; not closed here.
  final RagApiClient api;

  /// Null for a new questionnaire.
  final String? questionnaireId;

  @override
  State<QuestionnaireEditorScreen> createState() => _QuestionnaireEditorScreenState();
}

class _QuestionnaireEditorScreenState extends State<QuestionnaireEditorScreen> {
  final _title = TextEditingController();
  final List<QuestionEditState> _questions = [];

  /// Non-null for an existing questionnaire: loading, loaded, or failed.
  Future<void>? _loading;

  /// False until there is something to save: a new questionnaire is ready
  /// straight away, an existing one once it has loaded.
  bool _ready = false;

  bool _saving = false;
  bool _dirty = false;

  /// Set by the first save attempt. Problems are shown from then on, and
  /// clear themselves as they are fixed.
  bool _showProblems = false;

  bool get _isNew => widget.questionnaireId == null;

  @override
  void initState() {
    super.initState();
    if (_isNew) {
      _questions.add(QuestionEditState.blank());
      _ready = true;
    } else {
      _loading = _load();
    }
  }

  Future<void> _load() async {
    final detail = await widget.api.getQuestionnaire(widget.questionnaireId!);
    if (!mounted) return;
    setState(() {
      _title.text = detail.title;
      _questions
        ..clear()
        ..addAll(detail.questions.map(QuestionEditState.from));
      _ready = true;
    });
  }

  void _retryLoad() => setState(() => _loading = _load());

  @override
  void dispose() {
    _title.dispose();
    for (final q in _questions) {
      q.dispose();
    }
    super.dispose();
  }

  /// After adding, removing or moving a question: the whole list redraws.
  void _changed() => setState(() => _dirty = true);

  /// After an edit inside one question, which redraws itself. The screen only
  /// redraws once, the first time, so the back button starts asking.
  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  void _setAllExpanded(bool expanded) {
    setState(() {
      for (final q in _questions) {
        q.expanded = expanded;
      }
    });
  }

  QuestionnaireDraft get _draft => QuestionnaireDraft(
        title: _title.text,
        questions: [for (final q in _questions) q.toDefinition()],
      );

  Future<void> _save() async {
    final draft = _draft;
    final problems = draft.problems();
    if (problems.isNotEmpty) {
      setState(() {
        _showProblems = true;
        // Open every question that needs fixing, so none hides collapsed.
        for (final q in _questions) {
          if (q.toDefinition().problems().isNotEmpty) q.expanded = true;
        }
      });
      _report(
        problems.length == 1
            ? problems.single
            : 'Fix the ${problems.length} problems highlighted below.',
        error: true,
      );
      return;
    }

    setState(() => _saving = true);
    try {
      if (_isNew) {
        await widget.api.createQuestionnaire(draft);
      } else {
        await widget.api.updateQuestionnaire(widget.questionnaireId!, draft);
      }
      if (!mounted) return;
      _dirty = false;
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } catch (e) {
      _report('Could not save: $e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ));
  }

  Future<bool> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('Your edits to this questionnaire have not been saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  void _addQuestion() {
    _questions.add(QuestionEditState.blank());
    _changed();
  }

  void _remove(int index) {
    _questions.removeAt(index).dispose();
    _changed();
  }

  void _move(int from, int to) {
    _questions.insert(to, _questions.removeAt(from));
    _changed();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // An explicit pop is not held back by canPop, unlike the back button.
        if (await _confirmDiscard() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isNew ? 'New questionnaire' : 'Edit questionnaire'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton.icon(
                onPressed: _saving || !_ready ? null : _save,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                label: const Text('Save'),
              ),
            ),
          ],
        ),
        body: _loading == null
            ? _form()
            : FutureBuilder<void>(
                future: _loading,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    final error = snapshot.error;
                    return _LoadError(
                      message: error is ApiError ? error.message : '$error',
                      onRetry: _retryLoad,
                    );
                  }
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  return _form();
                },
              ),
      ),
    );
  }

  Widget _form() {
    final titleMissing = _showProblems && _title.text.trim().isEmpty;
    final allExpanded = _questions.every((q) => q.expanded);

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _title,
          // Only the title's own error message depends on its text.
          onChanged: (_) => _showProblems ? _changed() : _markDirty(),
          decoration: InputDecoration(
            labelText: 'Questionnaire title',
            helperText: 'Shown on the home page button and as the page heading.',
            errorText: titleMissing ? 'The questionnaire needs a title.' : null,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '${_questions.length} question${_questions.length == 1 ? '' : 's'}',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const Spacer(),
            if (_questions.isNotEmpty)
              TextButton(
                onPressed: () => _setAllExpanded(!allExpanded),
                child: Text(allExpanded ? 'Collapse all' : 'Expand all'),
              ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    );

    final footer = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_showProblems && _questions.isEmpty)
          Text(
            'Add at least one question.',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _addQuestion,
          icon: const Icon(Icons.add),
          label: const Text('Add question'),
        ),
      ],
    );

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        // A builder, so cards are only created as they scroll into view.
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
          itemCount: _questions.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) return header;
            if (i == _questions.length + 1) return footer;
            final index = i - 1;
            return QuestionEditorCard(
              key: _questions[index].key,
              index: index,
              state: _questions[index],
              showProblems: _showProblems,
              onEdited: _markDirty,
              onRemove: _questions.length > 1 ? () => _remove(index) : null,
              onMoveUp: index > 0 ? () => _move(index, index - 1) : null,
              onMoveDown:
                  index < _questions.length - 1 ? () => _move(index, index + 1) : null,
            );
          },
        ),
      ),
    );
  }
}

/// One question as the editor holds it: a controller per text box.
///
/// Inputs for every type are kept when the type changes, so flipping from
/// Radio to Ranking and back loses nothing. [toDefinition] sends only what the
/// current type uses.
class QuestionEditState {
  QuestionEditState({
    this.path,
    required QuestionType type,
    String question = '',
    List<String> answers = const [],
    String? leftText,
    String? rightText,
    List<String> options = const [],
    List<String> units = const [],
    this.expanded = true,
  })  : _type = type,
        question = TextEditingController(text: question),
        answers = [for (final a in answers) TextEditingController(text: a)],
        leftText = leftText == null ? null : TextEditingController(text: leftText),
        rightText = rightText == null ? null : TextEditingController(text: rightText),
        options = [for (final o in options) TextEditingController(text: o)],
        units = [for (final u in units) TextEditingController(text: u)] {
    _ensureAnswerRow();
  }

  factory QuestionEditState.blank() => QuestionEditState(type: QuestionType.textInput);

  factory QuestionEditState.from(QuestionDefinition q) => QuestionEditState(
        path: q.path,
        type: q.type,
        question: q.question,
        answers: q.answerArray,
        leftText: q.leftText,
        rightText: q.rightText,
        options: q.options,
        units: q.unitTypes,
        // Collapsed, so a long questionnaire opens as a readable list.
        expanded: false,
      );

  /// Stable across reordering, so each card keeps its own focus and state.
  final Key key = UniqueKey();

  /// Whether the card shows its inputs or just a one-line summary.
  bool expanded;

  /// The question's document; kept so past answers still refer to it.
  final String? path;

  QuestionType _type;
  QuestionType get type => _type;
  set type(QuestionType value) {
    _type = value;
    _ensureAnswerRow();
  }

  final TextEditingController question;
  final List<TextEditingController> answers;

  /// Null until the admin adds one: both are optional.
  TextEditingController? leftText;
  TextEditingController? rightText;

  final List<TextEditingController> options;
  final List<TextEditingController> units;

  /// Choice questions start with one answer box ready to type in.
  void _ensureAnswerRow() {
    if (_type.usesAnswerArray && answers.isEmpty) {
      answers.add(TextEditingController());
    }
  }

  QuestionDefinition toDefinition() => QuestionDefinition(
        path: path,
        type: type,
        question: question.text,
        answerArray: [for (final a in answers) a.text],
        leftText: leftText?.text,
        rightText: rightText?.text,
        options: [for (final o in options) o.text],
        unitTypes: [for (final u in units) u.text],
      );

  void dispose() {
    question.dispose();
    leftText?.dispose();
    rightText?.dispose();
    for (final c in [...answers, ...options, ...units]) {
      c.dispose();
    }
  }
}

/// One question in the editor: a one-line summary, expanding to its inputs.
///
/// Stateful so that typing redraws only this card. With dozens of questions,
/// redrawing the whole screen on every keystroke made typing visibly lag.
class QuestionEditorCard extends StatefulWidget {
  const QuestionEditorCard({
    super.key,
    required this.index,
    required this.state,
    required this.showProblems,
    required this.onEdited,
    this.onRemove,
    this.onMoveUp,
    this.onMoveDown,
  });

  final int index;
  final QuestionEditState state;
  final bool showProblems;

  /// Called after [state] has been changed in place. The card redraws itself.
  final VoidCallback onEdited;
  final VoidCallback? onRemove;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  State<QuestionEditorCard> createState() => _QuestionEditorCardState();
}

class _QuestionEditorCardState extends State<QuestionEditorCard> {
  QuestionEditState get state => widget.state;

  void _edited() {
    setState(() {});
    widget.onEdited();
  }

  void _toggle() => setState(() => state.expanded = !state.expanded);

  @override
  Widget build(BuildContext context) {
    final problems =
        widget.showProblems ? state.toDefinition().problems() : const <String>[];
    final scheme = Theme.of(context).colorScheme;
    final text = state.question.text.trim();

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: problems.isEmpty
          ? null
          : RoundedRectangleBorder(
              side: BorderSide(color: scheme.error),
              borderRadius: BorderRadius.circular(12),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _toggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Row(
                children: [
                  Icon(state.expanded ? Icons.expand_less : Icons.expand_more),
                  const SizedBox(width: 8),
                  Expanded(
                    child: state.expanded
                        ? Text(
                            'Question ${widget.index + 1}',
                            style: Theme.of(context).textTheme.titleMedium,
                          )
                        : Text(
                            '${widget.index + 1}. ${state.type.wireName} · '
                            '${text.isEmpty ? '(no question text)' : text}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                  if (!state.expanded && problems.isNotEmpty)
                    Tooltip(
                      message: problems.join('\n'),
                      child: Icon(Icons.error_outline, color: scheme.error),
                    ),
                  IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    tooltip: 'Move up',
                    onPressed: widget.onMoveUp,
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward),
                    tooltip: 'Move down',
                    onPressed: widget.onMoveDown,
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Remove question',
                    onPressed: widget.onRemove,
                  ),
                ],
              ),
            ),
          ),
          if (state.expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<QuestionType>(
                    initialValue: state.type,
                    decoration: const InputDecoration(
                      labelText: 'Question type',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final type in QuestionType.values)
                        DropdownMenuItem(value: type, child: Text(type.wireName)),
                    ],
                    onChanged: (type) {
                      if (type == null || type == state.type) return;
                      state.type = type;
                      _edited();
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: state.question,
                    onChanged: (_) => _edited(),
                    decoration: const InputDecoration(
                      labelText: 'Question',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  ..._typeFields(context),
                  for (final problem in problems)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(problem, style: TextStyle(color: scheme.error)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _typeFields(BuildContext context) {
    switch (state.type) {
      case QuestionType.radio:
      case QuestionType.multipleChoice:
        return [
          _sectionLabel(context, 'Answers'),
          ..._list(state.answers, itemLabel: 'Answer', minRows: 1),
          _addButton('Add answer', () => state.answers.add(TextEditingController())),
        ];

      case QuestionType.ranking:
        return [
          _sectionLabel(context, 'Items to rank', hint: 'Users drag these into order.'),
          ..._list(state.answers, itemLabel: 'Item', minRows: 1),
          _addButton('Add item', () => state.answers.add(TextEditingController())),
        ];

      case QuestionType.slider:
        return [
          _sectionLabel(
            context,
            'Scale labels',
            hint: 'Optional when the scale has options. Shown at each end of the track.',
          ),
          _optionalField(
            controller: state.leftText,
            label: 'Left label',
            onAdd: () => state.leftText = TextEditingController(),
            onRemove: () {
              state.leftText?.dispose();
              state.leftText = null;
            },
          ),
          _optionalField(
            controller: state.rightText,
            label: 'Right label',
            onAdd: () => state.rightText = TextEditingController(),
            onRemove: () {
              state.rightText?.dispose();
              state.rightText = null;
            },
          ),
          _sectionLabel(
            context,
            'Scale options',
            hint: 'Optional. With two or more, the slider stops at each one, '
                'left to right. Without, it runs from 0 to 100.',
          ),
          ..._list(state.options, itemLabel: 'Option', minRows: 0),
          _addButton('Add scale option', () => state.options.add(TextEditingController())),
        ];

      case QuestionType.number:
        return [
          _sectionLabel(
            context,
            'Units',
            hint: 'Optional, up to $kMaxUnitTypes. With two, users can switch between them.',
          ),
          ..._list(state.units, itemLabel: 'Unit', minRows: 0),
          if (state.units.length < kMaxUnitTypes)
            _addButton('Add unit', () => state.units.add(TextEditingController())),
        ];

      case QuestionType.textInput:
      case QuestionType.date:
        return const [];
    }
  }

  Widget _sectionLabel(BuildContext context, String label, {String? hint}) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            if (hint != null)
              Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );

  /// A growable list of text boxes, each removable while more than
  /// [minRows] remain.
  List<Widget> _list(
    List<TextEditingController> controllers, {
    required String itemLabel,
    required int minRows,
  }) =>
      [
        for (var i = 0; i < controllers.length; i++)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controllers[i],
                    onChanged: (_) => _edited(),
                    decoration: InputDecoration(
                      labelText: '$itemLabel ${i + 1}',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Remove ${itemLabel.toLowerCase()} ${i + 1}',
                  onPressed: controllers.length > minRows
                      ? () {
                          controllers.removeAt(i).dispose();
                          _edited();
                        }
                      : null,
                ),
              ],
            ),
          ),
      ];

  /// Just a + button until added, then a text box that can be removed again.
  Widget _optionalField({
    required TextEditingController? controller,
    required String label,
    required VoidCallback onAdd,
    required VoidCallback onRemove,
  }) {
    if (controller == null) {
      return _addButton(label, onAdd);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: (_) => _edited(),
              decoration: InputDecoration(
                labelText: label,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Remove ${label.toLowerCase()}',
            onPressed: () {
              onRemove();
              _edited();
            },
          ),
        ],
      ),
    );
  }

  Widget _addButton(String label, VoidCallback add) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () {
            add();
            _edited();
          },
          icon: const Icon(Icons.add),
          label: Text(label),
        ),
      );
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ),
        ),
      );
}
