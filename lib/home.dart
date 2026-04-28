import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:flutter/material.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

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
            const SignOutButton(),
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
    // Get questions:
    print('line 81');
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
  Future<List<dynamic>> get _questions => FirebaseFirestore.instance
      .collection('Questionaire')
      .doc(questionaire_ID)
      .get()
      .then((data) => data['questions']);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: await Future.value(_questions),
      builder: (BuildContext context, AsyncSnapshot<List<dynamic>> snapshot) {
        List<Widget> children;
        if (snapshot.hasData) {
          children = snapshot.data!
              .map<Widget>((question) => new QuestionWidget(question: question))
              .toList();
        } else {
          children = [];
        }
        return Column(children: children);
      },
    );
  }
}

class QuestionWidget extends StatelessWidget {
  QuestionWidget({required this.question});

  final dynamic question;

  //   required this.question, required this.question_type, this.answer_array, this.left_text, this.right_text});

  // final String question;
  // final String question_type;
  // final List<String>? answer_array;
  // final String? left_text;
  // final String? right_text;
  @override
  Widget build(BuildContext context) {
    print('line 172');
    if (question != null) {
      print('Question:');
      print(question);
      if (FirebaseAuth.instance.currentUser != null) {
        // var db = FirebaseFirestore.instance;
        // db.collection('Questionaire questions').doc(question).get().then(
        //   (doc) {

        //   }
        // );
      }
      String question_text = question!['question'];
      String question_type = question!['question_type'];
      List<String>? answer_array =  (question['answer_array'] as List?)?.cast<String>();;
      String? left_text = question!['left_text'];
      String? right_text = question!['right_text'];

      switch (question_type) {
        case 'Radio':
          if (answer_array != null) {
            return RadioQuestionWidget(
              question: question_text,
              answer_array: answer_array,
            );
          }

        case 'Multiple choice':
          if (answer_array != null) {
            return MultipleChoiceQuestionWidget(
              question: question_text,
              answer_array: answer_array,
            );
          }

        case 'Text input':
          return TextInputQuestionWidget(question: question_text);

        case 'Slider':
          if (left_text != null && right_text != null) {
            return SliderQuestionWidget(
              question: question_text,
              left_text: left_text,
              right_text: right_text,
            );
          }
      }
    }

    print('Error: invalid question type.');
    return Scaffold(appBar: AppBar(title: Text('Invalid question type.')));
  }
}

class RadioQuestionWidget extends StatelessWidget {
  RadioQuestionWidget({required this.question, required this.answer_array});

  final String question;
  final List<String> answer_array;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(question),
          ListTile(
            title: const Text('Fill color'),
            leading: Radio<RadioType>(
              value: RadioType.fillColor,
              fillColor: WidgetStateColor.resolveWith((
                Set<WidgetState> states,
              ) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.deepPurple;
                } else {
                  return Colors.deepPurple.shade200;
                }
              }),
            ),
          ),
          ListTile(
            title: const Text('Background color'),
            leading: Radio<RadioType>(
              value: RadioType.backgroundColor,
              backgroundColor: WidgetStateColor.resolveWith((
                Set<WidgetState> states,
              ) {
                if (states.contains(WidgetState.selected)) {
                  return Colors.greenAccent.withValues(alpha: 0.5);
                } else {
                  return Colors.grey.shade300.withValues(alpha: 0.3);
                }
              }),
            ),
          ),
          ListTile(
            title: const Text('Side'),
            leading: Radio<RadioType>(
              value: RadioType.side,
              side: WidgetStateBorderSide.resolveWith((
                Set<WidgetState> states,
              ) {
                if (states.contains(WidgetState.selected)) {
                  return const BorderSide(
                    color: Colors.red,
                    width: 4,
                    strokeAlign: BorderSide.strokeAlignCenter,
                  );
                } else {
                  return const BorderSide(
                    color: Colors.grey,
                    width: 1.5,
                    strokeAlign: BorderSide.strokeAlignCenter,
                  );
                }
              }),
            ),
          ),

          const ListTile(
            title: Text('Inner radius'),
            leading: Radio<RadioType>(
              value: RadioType.innerRadius,
              innerRadius: WidgetStatePropertyAll<double>(6),
            ),
        ),
      ],
    );
  }
}

class MultipleChoiceQuestionWidget extends StatelessWidget {
  MultipleChoiceQuestionWidget({
    required this.question,
    required this.answer_array,
  });

  final String question;
  final List<String> answer_array;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(question),
        TextField(
          decoration: InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Type your answer here',
          ),
        ),
      ],
    );
  }
}

class TextInputQuestionWidget extends StatelessWidget {
  TextInputQuestionWidget({required this.question});

  final String question;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(question),
        TextField(
          decoration: InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Type your answer here',
          ),
        ),
      ],
    );
  }
}

class SliderQuestionWidget extends StatelessWidget {
  SliderQuestionWidget({
    required this.question,
    required this.left_text,
    required this.right_text,
  });

  final String question;
  final String left_text;
  final String right_text;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(question),
        TextField(
          decoration: InputDecoration(
            border: OutlineInputBorder(),
            hintText: 'Type your answer here',
          ),
        ),
      ],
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
