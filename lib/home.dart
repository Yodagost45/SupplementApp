import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'models/question_response.dart';
import 'questions/question_widgets.dart';
import 'screens/admin_files_screen.dart';
import 'screens/admin_questionnaires_screen.dart';
import 'screens/recommendation_screen.dart';
import 'screens/generate_results_button.dart';
import 'services/answers_repository.dart';
import 'services/questionnaire_repository.dart';
import 'services/rag_api_client.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.loadQuestionnaires = fetchQuestionnaires});

  /// Injectable so widget tests need no Firestore.
  final QuestionnaireListLoader loadQuestionnaires;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final RagApiClient _api = RagApiClient();

  /// Cached so the admin check happens once per visit to this screen rather
  /// than on every rebuild.
  late Future<MeResponse> _me = _api.me();

  /// Every questionnaire, one button each.
  late Future<List<QuestionnaireSummary>> _questionnaires = widget.loadQuestionnaires();

  void _reloadQuestionnaires() {
    setState(() {
      _questionnaires = widget.loadQuestionnaires();
    });
  }

  Future<void> _openQuestionnaireEditor() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => AdminQuestionnairesScreen(api: _api),
      ),
    );
    // Whatever was created, renamed or deleted should show up here on return.
    if (mounted) _reloadQuestionnaires();
  }

  void _recheckAdmin() {
    setState(() {
      _me = _api.me();
    });
  }

  @override
  void dispose() {
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            icon: const Icon(Icons.person),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute<ProfileScreen>(
                  builder: (context) => ProfileScreen(
                    appBar: AppBar(title: const Text('User Profile')),
                    actions: [
                      SignedOutAction((context) {
                        Navigator.of(context).pop();
                      }),
                    ],
                    children: [
                      const Divider(),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: GenerateResultsButton(),
                      ),
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(2),
                        child: AspectRatio(
                          aspectRatio: 1,
                          child: Image.asset('assets/flutterfire_300x.png'),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
        automaticallyImplyLeading: false,
      ),
      // Scrollable: the column grows when the backend-unreachable card
      // appears, and on a short screen that pushed content off the bottom.
      body: SingleChildScrollView(
        child: Center(
          child: Column(
            children: [
            SizedBox(width: 250, child: Image.asset('assets/dash.png')),
            Text('Welcome!', style: Theme.of(context).textTheme.displaySmall),
            const MyIncrementButton(title: 'Increment'),
            FutureBuilder<List<QuestionnaireSummary>>(
              future: _questionnaires,
              builder: (context, snapshot) => _QuestionnaireButtons(
                snapshot: snapshot,
                onRetry: _reloadQuestionnaires,
              ),
            ),
            FutureBuilder<MeResponse>(
              future: _me,
              builder: (context, snapshot) {
                // A failed /me must not look the same as "you are not an
                // admin". Hiding both silently makes a misconfigured backend
                // indistinguishable from working correctly, which is exactly
                // the wrong thing to be quiet about.
                if (snapshot.hasError) {
                  return _BackendUnreachable(
                    error: snapshot.error!,
                    onRetry: _recheckAdmin,
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox.shrink();
                }
                if (snapshot.data?.isAdmin != true) {
                  return const SizedBox.shrink();
                }
                return Column(
                  children: [
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (context) => AdminFilesScreen(api: _api),
                          ),
                        );
                      },
                      icon: const Icon(Icons.library_books_outlined),
                      label: const Text('Manage documents'),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      onPressed: _openQuestionnaireEditor,
                      icon: const Icon(Icons.edit_note),
                      label: const Text('Edit questionnaires'),
                    ),
                  ],
                );
              },
            ),
              const SignOutButton(),
            ],
          ),
        ),
      ),
    );
  }
}

/// One button per questionnaire, each labelled with its title.
class _QuestionnaireButtons extends StatelessWidget {
  const _QuestionnaireButtons({required this.snapshot, required this.onRetry});

  final AsyncSnapshot<List<QuestionnaireSummary>> snapshot;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (snapshot.hasError) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Text('Could not load questionnaires: ${snapshot.error}', textAlign: TextAlign.center),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      );
    }
    if (snapshot.connectionState != ConnectionState.done) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: CircularProgressIndicator(),
      );
    }

    final questionnaires = snapshot.data ?? const <QuestionnaireSummary>[];
    if (questionnaires.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(8),
        child: Text('No questionnaires are available yet.'),
      );
    }

    return Column(
      children: [
        for (final questionnaire in questionnaires)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: ElevatedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (context) => QuestionaireScreen(
                      // Empty means untitled; null makes the screen fall back
                      // to its own generic heading.
                      title: questionnaire.title.isEmpty ? null : questionnaire.title,
                      questionaire_ID: questionnaire.id,
                    ),
                  ),
                );
              },
              child: Text(
                questionnaire.title.isEmpty ? 'Untitled questionnaire' : questionnaire.title,
              ),
            ),
          ),
      ],
    );
  }
}

/// Shown when `/me` fails, so a backend that cannot be reached announces
/// itself instead of quietly looking like a non-admin account.
///
/// Worth surfacing to every user, not just admins: if this call failed, the
/// questionnaire will not produce recommendations either.
class _BackendUnreachable extends StatelessWidget {
  const _BackendUnreachable({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  /// Where the app is running, when that is a meaningful thing to say.
  ///
  /// `Uri.base.origin` throws a StateError for any scheme other than http and
  /// https, and off the web `Uri.base` is a `file:` URI — so reading it
  /// unguarded crashed this widget on Android, iOS and macOS. The screen whose
  /// whole job is reporting a failure must not be the thing that fails.
  static String _whereFrom() {
    final base = Uri.base;
    final servedOverHttp = base.scheme == 'http' || base.scheme == 'https';
    return servedOverHttp
        ? 'Serving from ${base.origin} · API $apiBaseUrl'
        : 'API $apiBaseUrl';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final detail = error is ApiError ? (error as ApiError).message : '$error';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Row(
              children: [
                Icon(Icons.cloud_off, size: 18, color: scheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "Can't reach the recommendation server",
                    style: TextStyle(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              detail,
              style: TextStyle(fontSize: 12, color: scheme.onErrorContainer),
            ),
            const SizedBox(height: 4),
            Text(
              _whereFrom(),
              style: TextStyle(fontSize: 11, color: scheme.onErrorContainer),
            ),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class QuestionaireScreen extends StatefulWidget {
  const QuestionaireScreen({
    super.key,
    required this.questionaire_ID,
    this.title,
    this.loadQuestionnaireTitle = fetchQuestionnaireTitle,
  });

  final String questionaire_ID;

  /// What the caller already knows, if anything. Null makes this screen look
  /// the title up itself, so opening it directly — from a link or a test —
  /// still shows the right heading.
  final String? title;

  final QuestionnaireTitleLoader loadQuestionnaireTitle;

  @override
  State<QuestionaireScreen> createState() => _QuestionaireScreenState();
}

class _QuestionaireScreenState extends State<QuestionaireScreen> {
  late final Future<String?> _title = widget.title != null
      ? Future<String?>.value(widget.title)
      : widget.loadQuestionnaireTitle(widget.questionaire_ID);

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Please log in to answer a questionaire.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: FutureBuilder<String?>(
          future: _title,
          builder: (context, snapshot) => Text(snapshot.data ?? 'Questionnaire'),
        ),
      ),
      body: FutureQuestionBuilder(
        questionaire_ID: widget.questionaire_ID,
        userId: user.uid,
      ),
    );
  }
}

/// Which of the two bottom buttons is working, if either.
enum _QuizAction { generate, save }

class FutureQuestionBuilder extends StatefulWidget {
  const FutureQuestionBuilder({
    super.key,
    required this.questionaire_ID,
    required this.userId,
    this.loadQuestions = fetchQuestionnaireQuestions,
    this.saveAnswers = saveAnswersToFirestore,
    this.combinedSources = const CombinedAnswerSources(),
    this.openResults,
    this.restoreSavedAnswers = true,
  });

  final String questionaire_ID;
  final String userId;

  /// Injectable so widget tests need no Firestore.
  final QuestionnaireQuestionsLoader loadQuestions;
  final AnswersSaver saveAnswers;
  final CombinedAnswerSources combinedSources;

  /// Fills in the user's latest saved answers. Saved answers are read through
  /// [combinedSources]'s `loadSavedAnswers`.
  final bool restoreSavedAnswers;

  /// Shows the analysis once answers are saved. Null replaces this screen
  /// with a [RecommendationScreen]; tests pass a fake.
  final void Function(BuildContext context, RecommendationRequest request)? openResults;

  @override
  State<FutureQuestionBuilder> createState() => _FutureQuestionBuilderState();
}

class _FutureQuestionBuilderState extends State<FutureQuestionBuilder> {
  final ScrollController _scrollController = ScrollController();
  final Map<String, QuestionResponse> _answers = <String, QuestionResponse>{};
  _QuizAction? _busy;
  late final Future<List<Map<String, dynamic>>> _questionsFuture = _load();

  /// The latest saved answer to each question of this quiz, shown on open.
  Map<String, QuestionResponse> _restored = const {};

  Future<List<Map<String, dynamic>>> _load() async {
    // Both reads at once. The saved-answers read never throws, so it can wait
    // unobserved while the questions load.
    final saved = widget.restoreSavedAnswers
        ? _loadRestored()
        : Future.value(const <String, QuestionResponse>{});
    final questions = await widget.loadQuestions(widget.questionaire_ID);
    _restored = await saved;
    return questions;
  }

  Future<Map<String, QuestionResponse>> _loadRestored() async {
    try {
      final saved = await widget.combinedSources.loadSavedAnswers(widget.userId);
      return saved[widget.questionaire_ID] ?? const {};
    } catch (e) {
      // The quiz is still answerable from scratch; don't block it.
      print('[Questions] could not load saved answers: $e');
      return const {};
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _setAnswer(String questionId, QuestionResponse response) {
    _answers[questionId] = response;
  }

  bool _isAnswered(String questionId) => _answers[questionId]?.isAnswered ?? false;

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Saves every question of this quiz, then generates the analysis from the
  /// latest answers to every active questionnaire — this one included.
  ///
  /// Every question here must be answered: this is the quiz in front of the
  /// user, and a gap in it would be silently filled by an older answer.
  Future<void> _generateResults(List<Map<String, dynamic>> data) async {
    if (_busy != null) return;

    final unanswered = data.where((q) => !_isAnswered(q['_question_id'] as String)).length;
    if (unanswered > 0) {
      _snack('Please answer all ${data.length} question(s) before generating results.'
          ' ($unanswered unanswered)');
      return;
    }

    final answers = {
      for (final q in data) q['_question_id'] as String: _answers[q['_question_id'] as String]!,
    };

    setState(() => _busy = _QuizAction.generate);
    final RecommendationRequest request;
    var saved = false;
    try {
      await widget.saveAnswers(
        userId: widget.userId,
        questionnaireId: widget.questionaire_ID,
        answers: answers,
      );
      saved = true;
      final sources = widget.combinedSources;
      request = await CombinedAnswerSources(
        loadSavedAnswers: sources.loadSavedAnswers,
        loadActiveIds: sources.loadActiveIds,
        // This quiz's questions are already loaded; no need to read them again.
        loadQuestions: (id) =>
            id == widget.questionaire_ID ? Future.value(data) : sources.loadQuestions(id),
      ).build(widget.userId, justSaved: (widget.questionaire_ID, answers));
    } catch (e, st) {
      print('[Generate] failed: $e');
      print(st);
      if (!mounted) return;
      _snack(saved
          ? 'Your answers were saved, but results could not be generated: $e'
          : 'Failed to save your answers: $e');
      setState(() => _busy = null);
      return;
    }
    if (!mounted) return;

    final openResults = widget.openResults;
    if (openResults != null) {
      openResults(context, request);
      setState(() => _busy = null);
      return;
    }
    // Answers are saved either way; the analysis is a separate step that may
    // fail on its own, so replace this screen rather than popping back.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (context) => RecommendationScreen(api: RagApiClient(), request: request),
      ),
    );
  }

  /// Saves whatever has been answered so far, with no analysis. Partial is
  /// fine here: this is for coming back later, or for generating results from
  /// the profile once several quizzes have been saved.
  Future<void> _saveOnly(List<Map<String, dynamic>> data) async {
    if (_busy != null) return;

    final answered = {
      for (final q in data)
        if (_isAnswered(q['_question_id'] as String))
          q['_question_id'] as String: _answers[q['_question_id'] as String]!,
    };
    if (answered.isEmpty) {
      _snack('Answer at least one question before saving.');
      return;
    }

    setState(() => _busy = _QuizAction.save);
    try {
      await widget.saveAnswers(
        userId: widget.userId,
        questionnaireId: widget.questionaire_ID,
        answers: answered,
      );
      if (!mounted) return;
      final skipped = data.length - answered.length;
      _snack(skipped == 0
          ? 'Saved all ${answered.length} answer(s).'
          : 'Saved ${answered.length} answer(s). $skipped unanswered question(s) were not saved.');
    } catch (e, st) {
      print('[Save] failed: $e');
      print(st);
      if (!mounted) return;
      _snack('Failed to save: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _questionsFuture,
      builder: (BuildContext context, AsyncSnapshot<List<Map<String, dynamic>>> snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Error loading questions: ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data!;
        if (data.isEmpty) {
          return const Center(child: Text('No questions found for this questionaire.'));
        }
        return Column(
          children: [
            Expanded(
              child: Scrollbar(
                controller: _scrollController,
                child: SingleChildScrollView(
                  controller: _scrollController,
                  child: Column(
                    children: [
                      if (_restored.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            'Your last saved answers are filled in.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      for (var i = 0; i < data.length; i++) ...[
                        QuestionWidget(
                          key: ValueKey(data[i]['_question_id']),
                          question: data[i],
                          initialAnswer: _restored[data[i]['_question_id']],
                          onAnswerChanged: (answer) => _setAnswer(
                            data[i]['_question_id'] as String,
                            answer,
                          ),
                        ),
                        if (i < data.length - 1)
                          Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Divider(),
                              ),
                            ),
                          ),
                      ],
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ),
            ),
            _QuizActionBar(
              busy: _busy,
              onGenerate: () => _generateResults(data),
              onSave: () => _saveOnly(data),
            ),
          ],
        );
      },
    );
  }
}

/// The two buttons pinned under the questions, outside the scroll view so
/// they stay put while the questions scroll.
class _QuizActionBar extends StatelessWidget {
  const _QuizActionBar({required this.busy, required this.onGenerate, required this.onSave});

  final _QuizAction? busy;
  final VoidCallback onGenerate;
  final VoidCallback onSave;

  static const _spinner = SizedBox(
    height: 20,
    width: 20,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  @override
  Widget build(BuildContext context) {
    final idle = busy == null;
    return Material(
      elevation: 8,
      color: Theme.of(context).colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kQuestionMaxWidth),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: idle ? onGenerate : null,
                      child: busy == _QuizAction.generate
                          ? _spinner
                          : const Text('Generate Results'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      onPressed: idle ? onSave : null,
                      child: busy == _QuizAction.save ? _spinner : const Text('Save'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MyIncrementButton extends StatefulWidget {
  const MyIncrementButton({super.key, required this.title});

  // This widget is the home page of your application. It is stateful, meaning
  // that it has a State object (defined below) that contains fields that affect
  // how it looks.

  // This class is the configuration for the state. It holds the values (in this
  // case the title) provided by the parent (in this case the App widget) and
  // used by the build method of the State. Fields in a Widget subclass are
  // always marked "final".

  final String title;

  @override
  State<MyIncrementButton> createState() => _MyIncrementButtonState();
}

class _MyIncrementButtonState extends State<MyIncrementButton> {
  int _counter = 0; // Set state based on current increment stored in database

  void _incrementCounter() {
    setState(() {
      // This call to setState tells the Flutter framework that something has
      // changed in this State, which causes it to rerun the build method below
      // so that the display can reflect the updated values. If we changed
      // _counter without calling setState(), then the build method would not be
      // called again, and so nothing would appear to happen.

      if (FirebaseAuth.instance.currentUser != null) {
        var db = FirebaseFirestore.instance;
        db
            .collection('users')
            .doc(FirebaseAuth.instance.currentUser?.uid)
            .get()
            .then((doc) {
              final data = doc.data();
              print(data);
              if (data != null) {
                _counter = data['increment'];
              }
              _counter++;
              // Create a new user with a first and last name
              final user = <String, dynamic>{
                'ID': FirebaseAuth.instance.currentUser?.uid,
                'increment': _counter,
              };

              // Add a new document with a generated ID

              db
                  .collection('users')
                  .doc(FirebaseAuth.instance.currentUser?.uid)
                  .set(user, SetOptions(merge: true));
            }, onError: (e) => print("Error getting document: $e"));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // This method is rerun every time setState is called, for instance as done
    // by the _incrementCounter method above.
    //
    // The Flutter framework has been optimized to make rerunning build methods
    // fast, so that you can just rebuild anything that needs updating rather
    // than having to individually change instances of widgets.
    return ElevatedButton(
      onPressed: _incrementCounter,
      child: const Icon(Icons.add),
    );
    // return Scaffold(

    //   body: Center(
    //     // Center is a layout widget. It takes a single child and positions it
    //     // in the middle of the parent.
    //     child: Column(
    //       // Column is also a layout widget. It takes a list of children and
    //       // arranges them vertically. By default, it sizes itself to fit its
    //       // children horizontally, and tries to be as tall as its parent.
    //       //
    //       // Column has various properties to control how it sizes itself and
    //       // how it positions its children. Here we use mainAxisAlignment to
    //       // center the children vertically; the main axis here is the vertical
    //       // axis because Columns are vertical (the cross axis would be
    //       // horizontal).
    //       //
    //       // TRY THIS: Invoke "debug painting" (choose the "Toggle Debug Paint"
    //       // action in the IDE, or press "p" in the console), to see the
    //       // wireframe for each widget.
    //       mainAxisAlignment: .center,
    //       children: [
    //         const Text('You have pushed the button this many times:'),
    //         Text(
    //           '$_counter',
    //           style: Theme.of(context).textTheme.headlineMedium,
    //         ),
    //       ],
    //     ),
    //   ),
    //   floatingActionButton: FloatingActionButton(
    //     onPressed: _incrementCounter,
    //     tooltip: 'Increment',
    //     child: const Icon(Icons.add),
    //   ),
    // );
  }
}
