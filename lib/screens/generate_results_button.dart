import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/account_status.dart';
import '../services/answers_repository.dart';
import '../services/rag_api_client.dart';
import 'recommendation_screen.dart';
import 'subscribe_screen.dart';

/// Generates results from the user's most recent saved answer to every
/// question of every active questionnaire, for the profile page.
///
/// A quiz saved part-way through still counts for the questions that were
/// answered.
///
/// Subscribers only: anyone else is sent to subscribe.
class GenerateResultsButton extends StatefulWidget {
  const GenerateResultsButton({
    super.key,
    this.currentUserId,
    this.sources = const CombinedAnswerSources(),
    this.openResults,
    this.compact = false,
    this.loadMe = AccountStatus.me,
    this.openSubscribe = openSubscribeScreen,
  });

  /// Says whether the user is a subscriber.
  final MeLoader loadMe;

  /// Where a non-subscriber is sent.
  final void Function(BuildContext context) openSubscribe;

  /// True drops the caption under the button, for the profile header.
  final bool compact;

  /// Null reads the signed-in user from Firebase. Tests pass an id.
  final String? currentUserId;

  /// Injectable so widget tests need no Firestore.
  final CombinedAnswerSources sources;

  /// Null pushes a [RecommendationScreen]; tests pass a fake.
  final void Function(BuildContext context, RecommendationRequest request)? openResults;

  @override
  State<GenerateResultsButton> createState() => _GenerateResultsButtonState();
}

class _GenerateResultsButtonState extends State<GenerateResultsButton> {
  var _loading = false;

  Future<void> _generate() async {
    final userId = widget.currentUserId ?? FirebaseAuth.instance.currentUser?.uid;
    final messenger = ScaffoldMessenger.of(context);
    if (userId == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Sign in to generate results.')));
      return;
    }

    setState(() => _loading = true);
    final bool isSubscriber;
    try {
      isSubscriber = (await widget.loadMe()).isSubscriber;
    } catch (e) {
      print('[ProfileResults] could not check subscription: $e');
      if (!mounted) return;
      setState(() => _loading = false);
      messenger.showSnackBar(SnackBar(content: Text('Could not check your subscription: $e')));
      return;
    }
    if (!mounted) return;
    if (!isSubscriber) {
      setState(() => _loading = false);
      widget.openSubscribe(context);
      return;
    }

    final RecommendationRequest request;
    try {
      request = await widget.sources.build(userId);
    } catch (e, st) {
      print('[ProfileResults] failed to load saved answers: $e');
      print(st);
      if (!mounted) return;
      setState(() => _loading = false);
      messenger.showSnackBar(SnackBar(content: Text('Could not load your saved answers: $e')));
      return;
    }
    if (!mounted) return;
    setState(() => _loading = false);

    if (request.answers.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('No saved answers yet. Save a quiz first, then come back here.'),
        ),
      );
      return;
    }

    final openResults = widget.openResults;
    if (openResults != null) {
      openResults(context, request);
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RecommendationScreen(api: RagApiClient(), request: request),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final button = FilledButton.icon(
      onPressed: _loading ? null : _generate,
      icon: _loading
          ? const SizedBox(
              height: 18,
              width: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.auto_awesome),
      label: const Text('Generate Results'),
    );
    if (widget.compact) return button;
    return Column(
      children: [
        button,
        const SizedBox(height: 4),
        Text(
          'Uses your latest saved answers from every quiz.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
