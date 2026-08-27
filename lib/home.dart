import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'screens/admin_files_screen.dart';
import 'screens/recommendation_screen.dart';
import 'services/rag_api_client.dart';

const double kQuestionMaxWidth = 400.0;

TextStyle? _questionTextStyle(BuildContext context) {
  final base = Theme.of(context).textTheme.titleMedium;
  return base?.copyWith(
    fontWeight: FontWeight.bold,
    fontSize: (base.fontSize ?? 16) + 3,
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final RagApiClient _api = RagApiClient();

  /// Cached so the admin check happens once per visit to this screen rather
  /// than on every rebuild.
  late Future<MeResponse> _me = _api.me();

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
      body: Center(
        child: Column(
          children: [
            SizedBox(width: 250, child: Image.asset('assets/dash.png')),
            Text('Welcome!', style: Theme.of(context).textTheme.displaySmall),
            const MyIncrementButton(title: 'Increment'),
            ElevatedButton(
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => QuestionaireScreen(
                      title: 'Test Questionaire',
                      questionaire_ID: 'W7jyKf4VWHrPCwVsEB2r',
                    ),
                  ),
                );
              },
              child: Text('Do a questionaire'),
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
                return ElevatedButton.icon(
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
                );
              },
            ),
            const SignOutButton(),
          ],
        ),
      ),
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
              'Serving from ${Uri.base.origin} · API $apiBaseUrl',
              style: TextStyle(fontSize: 11, color: scheme.onErrorContainer),
            ),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class QuestionaireScreen extends StatelessWidget {
  QuestionaireScreen({required this.title, required this.questionaire_ID});

  final String title;
  final String questionaire_ID;

  @override
  Widget build(BuildContext context) {
    if (FirebaseAuth.instance.currentUser != null) {
      return Scaffold(
        appBar: AppBar(title: Text(this.title)),
        body: Center(
          child: FutureQuestionBuilder(questionaire_ID: questionaire_ID),
        ),
      );
    } else {
      return Scaffold(
        appBar: AppBar(title: Text('Please log in to answer a questionaire.')),
      );
    }

    // Build questions
    // Widget array?
    // List<Widget>

    //Loop through questions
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
  final Map<String, String> _answers = <String, String>{};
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

  void _setAnswer(String questionId, String answer) {
    _answers[questionId] = answer;
  }

  bool _isAnswered(String questionId) {
    final answer = _answers[questionId];
    return answer != null && answer.isNotEmpty;
  }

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
        'user_answer': _answers[questionId],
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
                    _answers[question['_question_id'] as String] ?? '',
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

class QuestionWidget extends StatelessWidget {
  QuestionWidget({super.key, required this.question, required this.onAnswerChanged});

  final dynamic question;
  final ValueChanged<String> onAnswerChanged;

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
            );
          }

        case 'Multiple choice':
          if (answer_array != null) {
            return MultipleChoiceQuestionWidget(
              question: question_text,
              answer_array: answer_array,
              onAnswerChanged: onAnswerChanged,
            );
          }

        case 'Text input':
          return TextInputQuestionWidget(
            question: question_text,
            onAnswerChanged: onAnswerChanged,
          );

        case 'Slider':
          if (left_text != null && right_text != null) {
            return SliderQuestionWidget(
              question: question_text,
              left_text: left_text,
              right_text: right_text,
              onAnswerChanged: onAnswerChanged,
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
  });

  final String question;
  final List<String> answer_array;
  final ValueChanged<String> onAnswerChanged;

  @override
  State<RadioQuestionWidget> createState() => _RadioQuestionWidgetState();
}

class _RadioQuestionWidgetState extends State<RadioQuestionWidget> {
  String? _selected;

  void _selectOption(String? option) {
    if (option == _selected) return;
    setState(() {
      _selected = option;
    });
    widget.onAnswerChanged(option ?? '');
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
                style: _questionTextStyle(context),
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
  });

  final String question;
  final List<String> answer_array;
  final ValueChanged<String> onAnswerChanged;

  @override
  State<MultipleChoiceQuestionWidget> createState() =>
      _MultipleChoiceQuestionWidgetState();
}

class _MultipleChoiceQuestionWidgetState
    extends State<MultipleChoiceQuestionWidget> {
  final Set<String> _selected = <String>{};

  void _toggleOption(String option) {
    setState(() {
      if (!_selected.add(option)) {
        _selected.remove(option);
      }
    });
    widget.onAnswerChanged(_selected.join('; '));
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
                style: _questionTextStyle(context),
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
  });

  final String question;
  final ValueChanged<String> onAnswerChanged;

  @override
  State<TextInputQuestionWidget> createState() =>
      _TextInputQuestionWidgetState();
}

class _TextInputQuestionWidgetState extends State<TextInputQuestionWidget> {
  final TextEditingController _controller = TextEditingController();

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
                style: _questionTextStyle(context),
              ),
            ),
            TextField(
              controller: _controller,
              onChanged: widget.onAnswerChanged,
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
  SliderQuestionWidget({
    super.key,
    required this.question,
    required this.left_text,
    required this.right_text,
    required this.onAnswerChanged,
  });

  final String question;
  final String left_text;
  final String right_text;
  final ValueChanged<String> onAnswerChanged;

  @override
  State<SliderQuestionWidget> createState() => _SliderQuestionWidgetState();
}

class _SliderQuestionWidgetState extends State<SliderQuestionWidget> {
  double _value = 50.0;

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
                style: _questionTextStyle(context),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      widget.left_text,
                      textAlign: TextAlign.left,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      widget.right_text,
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Slider(
                value: _value,
                min: 0,
                max: 100,
                onChanged: (double newValue) {
                  setState(() {
                    _value = newValue;
                  });
                  widget.onAnswerChanged(newValue.toString());
                },
              ),
            ),
          ],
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
