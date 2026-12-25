import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'models/question_response.dart';
import 'questions/question_widgets.dart';
import 'questions/quiz_progress_bar.dart';
import 'screens/admin_files_screen.dart';
import 'screens/admin_news_screen.dart';
import 'screens/admin_questionnaires_screen.dart';
import 'screens/recommendation_screen.dart';
import 'screens/generate_results_button.dart';
import 'screens/subscribe_screen.dart';
import 'services/account_status.dart';
import 'screens/profile_widgets.dart';
import 'services/answers_repository.dart';
import 'services/questionnaire_repository.dart';
import 'services/rag_api_client.dart';

/// The profile page: who you are, your stats, and five tabs of your stuff.
///
/// Replaces both the old home page and the old profile screen. Account
/// settings (the old profile screen) open from Edit profile; sign out and
/// the admin tools live in the menu at the top right.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.loadQuestionnaires = fetchQuestionnaires,
    this.loadMe,
    this.user,
    this.stats = const ProfileStats(),
    this.today,
    this.refreshUser,
    this.openAccountSettings,
  });

  /// Injectable so widget tests need no Firestore.
  final QuestionnaireListLoader loadQuestionnaires;

  /// Null asks the backend, through [AccountStatus]. Tests pass their own.
  final Future<MeResponse> Function()? loadMe;

  /// Null reads the signed-in Firebase user. Tests pass their own.
  final ProfileUser? user;

  /// Zero for everyone until these are tracked.
  final ProfileStats stats;

  /// For the calendar tab. Null means now.
  final DateTime? today;

  /// Re-reads the user after Edit profile closes. Null reloads the signed-in
  /// Firebase user. Tests pass their own.
  final Future<ProfileUser> Function()? refreshUser;

  /// Opens the account settings screen. Null opens FirebaseUI's. Tests pass
  /// their own.
  final Future<void> Function(BuildContext context)? openAccountSettings;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final RagApiClient _api = RagApiClient();

  /// Cached so the admin check happens once per visit to this screen rather
  /// than on every rebuild.
  late Future<MeResponse> _me = _loadMe();

  /// Every questionnaire, one row each.
  late Future<List<QuestionnaireSummary>> _questionnaires = widget.loadQuestionnaires();

  late ProfileUser _user = widget.user ?? ProfileUser.current();

  /// Keeps the name and picture current when they change elsewhere, such as
  /// on the account settings screen. Only for the real signed-in user.
  StreamSubscription<User?>? _userChanges;

  @override
  void initState() {
    super.initState();
    if (widget.user == null) {
      _userChanges = FirebaseAuth.instance.userChanges().listen((_) {
        if (mounted) setState(() => _user = ProfileUser.current());
      });
    }
  }

  @override
  void dispose() {
    _userChanges?.cancel();
    _api.close();
    super.dispose();
  }

  /// Reloads the signed-in user from Firebase, so a name changed on the
  /// account settings screen shows without signing out and back in.
  static Future<ProfileUser> _reloadFirebaseUser() async {
    await FirebaseAuth.instance.currentUser?.reload();
    return ProfileUser.current();
  }

  Future<MeResponse> _loadMe({bool refresh = false}) =>
      (widget.loadMe ?? () => AccountStatus.me(refresh: refresh))();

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

  void _openAdminNews() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (context) => AdminNewsScreen(api: _api)),
    );
  }

  void _openAdminFiles() {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (context) => AdminFilesScreen(api: _api)),
    );
  }

  void _recheckAdmin() {
    setState(() {
      _me = _loadMe(refresh: true);
    });
  }

  /// The account settings screen from FirebaseUI: name, sign-in methods,
  /// delete account. This was the old profile page.
  Future<void> _openAccountSettings() async {
    final open = widget.openAccountSettings ?? _openFirebaseAccountSettings;
    await open(context);
    if (!mounted) return;
    try {
      final user = await (widget.refreshUser ?? _reloadFirebaseUser)();
      if (mounted) setState(() => _user = user);
    } catch (e) {
      // Signed out or offline: keep showing what we had.
      print('[Profile] could not refresh the user: $e');
    }
  }

  static Future<void> _openFirebaseAccountSettings(BuildContext context) {
    return Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (context) => ProfileScreen(
          appBar: AppBar(title: const Text('Edit profile')),
          actions: [
            SignedOutAction((context) {
              Navigator.of(context).pop();
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _openMenu() async {
    final me = await _me.then<MeResponse?>((m) => m, onError: (_) => null);
    if (!mounted) return;
    final isAdmin = me?.isAdmin == true;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isAdmin) ...[
              ListTile(
                leading: const Icon(Icons.library_books_outlined),
                title: const Text('Manage documents'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openAdminFiles();
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_note),
                title: const Text('Edit questionnaires'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openQuestionnaireEditor();
                },
              ),
              ListTile(
                leading: const Icon(Icons.newspaper),
                title: const Text('Edit news'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openAdminNews();
                },
              ),
              const Divider(),
            ],
            ListTile(
              leading: const Icon(Icons.logout),
              title: const Text('Sign out'),
              onTap: () {
                Navigator.pop(sheetContext);
                FirebaseAuth.instance.signOut();
              },
            ),
          ],
        ),
      ),
    );
  }

  /// One tab's content, under the pinned tab bar.
  Widget _tab(String key, List<Widget> children) => Builder(
        builder: (context) => CustomScrollView(
          key: PageStorageKey<String>(key),
          slivers: [
            SliverOverlapInjector(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
            ),
            SliverList(delegate: SliverChildListDelegate(children)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: profileTabs.length,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text(
            'Profile',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.menu),
              tooltip: 'Menu',
              onPressed: _openMenu,
            ),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverToBoxAdapter(
              child: Column(
                children: [
                  ProfileHeader(
                    user: _user,
                    stats: widget.stats,
                    onEditProfile: _openAccountSettings,
                    generateResults: GenerateResultsButton(
                      compact: true,
                      loadMe: () => _me,
                    ),
                  ),
                  FutureBuilder<MeResponse>(
                    future: _me,
                    builder: (context, snapshot) {
                      // A failed /me must not look the same as "you are not
                      // an admin". Hiding both silently makes a misconfigured
                      // backend indistinguishable from working correctly,
                      // which is exactly the wrong thing to be quiet about.
                      if (snapshot.hasError) {
                        return _BackendUnreachable(
                          error: snapshot.error!,
                          onRetry: _recheckAdmin,
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ],
              ),
            ),
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: const SliverPersistentHeader(
                pinned: true,
                delegate: ProfileTabBarDelegate(),
              ),
            ),
          ],
          body: TabBarView(
            children: [
              _tab('quizzes', [
                FutureBuilder<List<QuestionnaireSummary>>(
                  future: _questionnaires,
                  builder: (context, snapshot) => _QuestionnaireList(
                    snapshot: snapshot,
                    onRetry: _reloadQuestionnaires,
                  ),
                ),
              ]),
              _tab('answers', const [
                ProfileEmptyTab(
                  icon: Icons.auto_awesome_outlined,
                  message: 'Results you generate will be listed here.',
                ),
              ]),
              _tab('searches', const [
                ProfileEmptyTab(
                  icon: Icons.history,
                  message: 'Your past searches will be listed here.',
                ),
              ]),
              _tab('posts', const [
                ProfileEmptyTab(
                  icon: Icons.chat_bubble_outline,
                  message: 'Your posts and comments will be listed here.',
                ),
              ]),
              _tab('stats', [
                FutureBuilder<MeResponse>(
                  future: _me,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      // The banner above already says the server is down.
                      return const ProfileEmptyTab(
                        icon: Icons.cloud_off,
                        message: 'Could not check your subscription.',
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    if (!snapshot.data!.isSubscriber) {
                      return const SubscribePrompt(
                        message: 'Calendar stats are for subscribers. Subscribe to see '
                            'your supplement streaks and monthly trends.',
                      );
                    }
                    return CalendarStatsTab(today: widget.today);
                  },
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// One row per questionnaire, each labelled with its title.
class _QuestionnaireList extends StatelessWidget {
  const _QuestionnaireList({required this.snapshot, required this.onRetry});

  final AsyncSnapshot<List<QuestionnaireSummary>> snapshot;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (snapshot.hasError) {
      return Padding(
        padding: const EdgeInsets.all(16),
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
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final questionnaires = snapshot.data ?? const <QuestionnaireSummary>[];
    if (questionnaires.isEmpty) {
      return const ProfileEmptyTab(
        icon: Icons.checklist,
        message: 'No questionnaires are available yet.',
      );
    }

    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Quizzes you can take',
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
        for (final questionnaire in questionnaires)
          ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.quiz_outlined, color: scheme.onPrimaryContainer),
            ),
            title: Text(
              questionnaire.title.isEmpty ? 'Untitled questionnaire' : questionnaire.title,
            ),
            subtitle: Text(
              questionnaire.questionCount == 1
                  ? '1 question'
                  : '${questionnaire.questionCount} questions',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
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
    this.loadMe = AccountStatus.me,
    this.openSubscribe = openSubscribeScreen,
  });

  final String questionaire_ID;
  final String userId;

  /// Says whether the user is a subscriber: only subscribers can generate.
  final MeLoader loadMe;

  /// Where a non-subscriber is sent on Generate Results.
  final void Function(BuildContext context) openSubscribe;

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

  /// Ranking questions still showing a starting order the user has not seen.
  /// They count as unanswered until they have been on screen, unless a saved
  /// order was filled in.
  final Set<String> _unseenRankings = {};

  final GlobalKey _viewportKey = GlobalKey();
  final Map<String, GlobalKey> _questionKeys = {};
  bool _seenCheckScheduled = false;

  Future<List<Map<String, dynamic>>> _load() async {
    // Both reads at once. The saved-answers read never throws, so it can wait
    // unobserved while the questions load.
    final saved = widget.restoreSavedAnswers
        ? _loadRestored()
        : Future.value(const <String, QuestionResponse>{});
    final questions = await widget.loadQuestions(widget.questionaire_ID);
    _restored = await saved;
    for (final q in questions) {
      final id = q['_question_id'] as String;
      _questionKeys[id] = GlobalKey();
      if (q['question_type'] != 'Ranking') continue;
      final options = (q['answer_array'] as List?)?.cast<String>() ?? const <String>[];
      if (RankingQuestionWidget.restoredOrder(_restored[id], options) == null) {
        _unseenRankings.add(id);
      }
    }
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
    final wasAnswered = _isAnswered(questionId);
    // A ranking's first report is its starting order; any later one is the
    // user dragging, so they have certainly seen it.
    if (_answers.containsKey(questionId)) _unseenRankings.remove(questionId);
    _answers[questionId] = response;
    // Only the progress bar depends on this, and only on answered or not.
    if (_isAnswered(questionId) != wasAnswered) setState(() {});
  }

  bool _isAnswered(String questionId) =>
      !_unseenRankings.contains(questionId) && (_answers[questionId]?.isAnswered ?? false);

  /// Looks for newly seen rankings after the next frame. Deferred because
  /// scroll notifications can arrive mid-layout.
  bool _scheduleSeenCheck(Notification _) {
    if (_unseenRankings.isEmpty || _seenCheckScheduled) return false;
    _seenCheckScheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _seenCheckScheduled = false;
        if (mounted) _markSeenRankings();
      })
      ..ensureVisualUpdate();
    return false;
  }

  void _markSeenRankings() {
    final height = _viewportKey.currentContext?.size?.height;
    if (height == null) return;
    final seen = _unseenRankings.where((id) {
      final span = _spanInViewport(id);
      if (span == null) return false;
      // Its end is on screen, or it is so tall that it fills the screen.
      return (span.bottom > 0 && span.bottom <= height) ||
          (span.top <= 0 && span.bottom >= height);
    }).toList();
    if (seen.isNotEmpty) setState(() => _unseenRankings.removeAll(seen));
  }

  /// Where a question sits relative to the top of the visible area.
  ({double top, double bottom})? _spanInViewport(String questionId) {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    final box = _questionKeys[questionId]?.currentContext?.findRenderObject();
    if (viewport == null || box is! RenderBox) return null;
    final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
    return (top: top, bottom: top + box.size.height);
  }

  /// Scrolls to the next unanswered question below the current position, or
  /// back to the first one when there is none further down.
  void _goToNextUnanswered(List<Map<String, dynamic>> data) {
    final position = _scrollController.position;
    final targets = [
      for (final q in data)
        if (!_isAnswered(q['_question_id'] as String))
          if (_spanInViewport(q['_question_id'] as String) case final span?)
            (position.pixels + span.top).clamp(0.0, position.maxScrollExtent),
    ];
    if (targets.isEmpty) return;
    _scrollController.animateTo(
      targets.firstWhere((t) => t > position.pixels + 1, orElse: () => targets.first),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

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

    // Checked first, so a non-subscriber is not asked to finish the quiz only
    // to be told to subscribe. Save still works for them.
    setState(() => _busy = _QuizAction.generate);
    final bool isSubscriber;
    try {
      isSubscriber = (await widget.loadMe()).isSubscriber;
    } catch (e) {
      print('[Generate] could not check subscription: $e');
      if (!mounted) return;
      setState(() => _busy = null);
      _snack('Could not check your subscription: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (!isSubscriber) {
      widget.openSubscribe(context);
      return;
    }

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
            QuizProgressBar(
              answered: data.where((q) => _isAnswered(q['_question_id'] as String)).length,
              total: data.length,
              onTap: () => _goToNextUnanswered(data),
            ),
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                // Also sent on first layout and when the screen is resized.
                onNotification: _scheduleSeenCheck,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _scheduleSeenCheck,
                  child: Scrollbar(
                    controller: _scrollController,
                    child: SingleChildScrollView(
                      key: _viewportKey,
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
                              key: _questionKeys[data[i]['_question_id']],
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
