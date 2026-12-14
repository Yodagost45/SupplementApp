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
    if (FirebaseAuth.instance.currentUser == null) {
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
      body: Center(
        child: FutureQuestionBuilder(questionaire_ID: widget.questionaire_ID),
      ),
    );
  }
}

class FutureQuestionBuilder extends StatefulWidget {
  const FutureQuestionBuilder({super.key, required this.questionaire_ID});
  final String questionaire_ID;

  @override
  State<FutureQuestionBuilder> createState() =>
      _FutureQuestionBuilderState(questionaire_ID: questionaire_ID);
}

class _FutureQuestionBuilderState extends State<FutureQuestionBuilder> {
  _FutureQuestionBuilderState({required this.questionaire_ID});

  final String questionaire_ID;
  final ScrollController _scrollController = ScrollController();
  final Map<String, QuestionResponse> _answers = <String, QuestionResponse>{};
  bool _isSubmitting = false;
  late final Future<List<Map<String, dynamic>>> _questionsFuture;

  @override
  void initState() {
    super.initState();
    _questionsFuture = _fetchQuestions();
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

  Future<void> _handleSubmit(List<Map<String, dynamic>> data) async {
    if (_isSubmitting) return;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      print('[Submit] no user logged in');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('You must be logged in to submit.')),
      );
      return;
    }

    final unanswered = data
        .where((q) => !_isAnswered(q['_question_id'] as String))
        .toList();
    if (unanswered.isNotEmpty) {
      print('[Submit] ${unanswered.length} unanswered question(s)');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Please answer all ${data.length} question(s) before submitting.'
            ' (${unanswered.length} unanswered)',
          ),
        ),
      );
      return;
    }

    setState(() {
      _isSubmitting = true;
    });

    final db = FirebaseFirestore.instance;
    final batch = db.batch();
    final results = db.collection('questionaire_results');

    for (final q in data) {
      final questionId = q['_question_id'] as String;
      final docRef = results.doc();
      batch.set(docRef, {
        'questionaire_ID': questionaire_ID,
        'questionaire_question_ID': questionId,
        'timestamp': FieldValue.serverTimestamp(),
        'user_ID': user.uid,
        // String, List<String> or num depending on the question type — a
        // ranking is stored as an ordered array so the order survives.
        'user_answer': _answers[questionId]?.value,
        // Only Number carries a unit, and it is the unit that was on screen
        // when the answer was given. Nothing is converted, so without this the
        // number is ambiguous.
        if (_answers[questionId]?.unit != null)
          'user_answer_unit': _answers[questionId]!.unit,
      });
    }

    try {
      await batch.commit();
      print('[Submit] success, ${data.length} answer(s) saved');
      if (!mounted) return;

      // Answers are saved either way; the analysis is a separate step that may
      // fail on its own, so replace this screen rather than popping back.
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (context) => RecommendationScreen(
            api: RagApiClient(),
            request: RecommendationRequest(
              questionnaireId: questionaire_ID,
              answers: [
                for (final question in data)
                  toQuestionAnswer(
                    question,
                    _answers[question['_question_id'] as String] ??
                        QuestionResponse.empty,
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (e, st) {
      print('[Submit] failed: $e');
      print(st);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to submit: $e')),
      );
      setState(() {
        _isSubmitting = false;
      });
    }
  }

  Future<List<Map<String, dynamic>>> _fetchQuestions() async {
    print('[_questions] Fetching questionaire: $questionaire_ID');
    try {
      final data = await FirebaseFirestore.instance
          .collection('Questionaire')
          .doc(questionaire_ID)
          .get();
      print('[_questions] Firestore .get() succeeded. exists=${data.exists}');

      if (!data.exists) {
        print(
            '[_questions] WARNING: document does not exist for id "$questionaire_ID"');
        return <Map<String, dynamic>>[];
      }

      final raw = data['questions'];
      print('[_questions] raw "questions" field runtimeType=${raw.runtimeType}');
      print('[_questions] raw value: $raw');

      if (raw == null) {
        print('[_questions] WARNING: "questions" field is null');
        return <Map<String, dynamic>>[];
      }
      if (raw is! List) {
        print(
            '[_questions] ERROR: "questions" is not a List, it is ${raw.runtimeType}');
        return <Map<String, dynamic>>[];
      }

      final results = <Map<String, dynamic>>[];
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        print(
            '[_questions] item[$i] runtimeType=${item.runtimeType}');

        if (item is DocumentReference) {
          print('[_questions] item[$i] is a DocumentReference -> ${item.path}');
          final refSnap = await item.get();
          if (!refSnap.exists) {
            print(
                '[_questions] WARNING: referenced doc ${item.path} does not exist, skipping');
            continue;
          }
          final refData = refSnap.data();
          if (refData is Map) {
            final map = Map<String, dynamic>.from(refData);
            map['_question_id'] = refSnap.id;
            results.add(map);
          } else {
            print(
                '[_questions] WARNING: referenced doc ${item.path} data is not a Map (got ${refData.runtimeType}), skipping');
          }
        } else if (item is Map) {
          final map = Map<String, dynamic>.from(item);
          map['_question_id'] ??= 'inline_$i';
          results.add(map);
        } else {
          print(
              '[_questions] WARNING: unexpected item type ${item.runtimeType} at index $i, skipping');
        }
      }

      print('[_questions] Loaded ${results.length} question(s) successfully');
      return results;
    } catch (e, st) {
      print('[_questions] FAILED: $e');
      print(st);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _questionsFuture,
      builder: (BuildContext context,
          AsyncSnapshot<List<Map<String, dynamic>>> snapshot) {
        if (snapshot.hasError) {
          return Text('Error loading questions: ${snapshot.error}');
        }
        if (!snapshot.hasData) {
          return const CircularProgressIndicator();
        }
        final data = snapshot.data!;
        if (data.isEmpty) {
          return const Text('No questions found for this questionaire.');
        }
        return Scrollbar(
          controller: _scrollController,
          child: SingleChildScrollView(
            controller: _scrollController,
            child: Column(
              children: [
                for (var i = 0; i < data.length; i++) ...[
                  QuestionWidget(
                    key: ValueKey(data[i]['_question_id']),
                    question: data[i],
                    onAnswerChanged: (answer) => _setAnswer(
                      data[i]['_question_id'] as String,
                      answer,
                    ),
                  ),
                  if (i < data.length - 1)
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: kQuestionMaxWidth,
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Divider(),
                        ),
                      ),
                    ),
                ],
                Center(
                  child: ConstrainedBox(
                    constraints:
                        const BoxConstraints(maxWidth: kQuestionMaxWidth),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 24,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding:
                                const EdgeInsets.symmetric(vertical: 20),
                            side: const BorderSide(
                              color: Colors.grey,
                              width: 1,
                            ),
                            shape: const RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.all(Radius.circular(4)),
                            ),
                          ),
                          onPressed:
                              _isSubmitting ? null : () => _handleSubmit(data),
                          child: _isSubmitting
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text(
                                  'Submit',
                                  style: TextStyle(fontSize: 18),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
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
