import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/rag_api_client.dart';
import '../widgets/copy_separated.dart';
import '../widgets/copyable_area.dart';

/// Shows the analysis of a completed questionnaire.
///
/// The request runs for tens of seconds, so this renders the searches as they
/// happen rather than a bare spinner — the user can see it working through
/// their answers.
class RecommendationScreen extends StatefulWidget {
  const RecommendationScreen({super.key, required this.api, required this.request});

  /// **This screen takes ownership of [api] and closes it on dispose.**
  ///
  /// It replaces the questionnaire route, so it outlives whatever pushed it —
  /// a caller that closed the client in its own dispose would pull the
  /// connection out from under an analysis still in flight.
  final RagApiClient api;

  final RecommendationRequest request;

  @override
  State<RecommendationScreen> createState() => _RecommendationScreenState();
}

class _RecommendationScreenState extends State<RecommendationScreen> {
  StreamSubscription<AgentEvent>? _subscription;

  final List<String> _searches = [];
  RecommendationResult? _result;
  ApiError? _error;
  var _done = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    // Cancelling aborts the HTTP request, which stops the backend calling —
    // and billing for — an answer nobody will read.
    _subscription?.cancel();
    widget.api.close();
    super.dispose();
  }

  void _start() {
    setState(() {
      _searches.clear();
      _result = null;
      _error = null;
      _done = false;
    });

    _subscription?.cancel();
    _subscription = widget.api.recommend(widget.request).listen(
      (event) {
        if (!mounted) return;
        setState(() {
          switch (event) {
            case ToolStartEvent(:final query):
              _searches.add(query);
            case RecommendationsEvent(:final result):
              _result = result;
            case ErrorEvent(:final code, :final message):
              _error = ApiError(code: code, message: message);
            case DoneEvent():
              _done = true;
            case TokenEvent():
            case ThinkingEvent():
            case ToolEndEvent():
              break;
          }
        });
      },
      onError: (Object error) {
        if (!mounted) return;
        setState(() {
          _error = error is ApiError
              ? error
              : ApiError(code: 'network_error', message: '$error');
        });
      },
      onDone: () {
        if (!mounted) return;
        // A stream that closes with neither a result nor an error means the
        // connection dropped mid-analysis; say so rather than spinning forever.
        setState(() {
          if (_result == null && _error == null) {
            _error = const ApiError(
              code: 'stream_closed',
              message: 'The connection closed before the analysis finished.',
            );
          }
          _done = true;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Your results')),
      body: switch ((_error, _result)) {
        (final ApiError error, _) => _Failure(error: error, onRetry: _start),
        (_, final RecommendationResult result) => _Results(result: result),
        _ => _Working(searches: _searches, finished: _done),
      },
    );
  }
}

class _Working extends StatelessWidget {
  const _Working({required this.searches, required this.finished});

  final List<String> searches;
  final bool finished;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 24),
              Center(
                child: Text(
                  finished ? 'Finishing up…' : 'Reading the research…',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(height: 8),
              const Center(
                child: Text(
                  'This can take a minute.',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
              if (searches.isNotEmpty) ...[
                const SizedBox(height: 24),
                for (final search in searches)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.search, size: 16, color: Colors.grey),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            search,
                            style: const TextStyle(color: Colors.grey, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The finished analysis. Its text can be selected and copied, so it can be
/// shared with a doctor or looked up.
class _Results extends StatelessWidget {
  const _Results({required this.result});

  final RecommendationResult result;

  @override
  Widget build(BuildContext context) {
    return CopyableArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: CopySeparated(
            separator: '\n\n',
            child: Column(
              children: [
                Expanded(child: _scrollingBody(context)),
                // Pinned rather than appended to the list. It used to sit at the
                // bottom of the scroll, where a long result pushed it off-screen —
                // which is precisely when it matters most.
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: _Disclaimer(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _scrollingBody(BuildContext context) {
    // Not a ListView: that only builds what is near the screen, so "select
    // all" would miss the rest.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: CopySeparated(
        separator: '\n\n',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (result.summary.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    result.summary,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            if (result.recommendations.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'The reference documents do not support any specific '
                  'suggestion based on these answers.',
                  textAlign: TextAlign.center,
                ),
              ),
            for (final recommendation in result.recommendations)
              CopySeparated(child: _RecommendationCard(recommendation: recommendation)),
            if (result.notCovered.isNotEmpty)
              CopySeparated(child: _NotCovered(items: result.notCovered)),
          ],
        ),
      ),
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({required this.recommendation});

  final Recommendation recommendation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    recommendation.supplement,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
                _PriorityChip(priority: recommendation.priority),
              ],
            ),
            const SizedBox(height: 4),
            _EvidenceLabel(tier: recommendation.evidenceTier),
            const SizedBox(height: 12),
            Text(recommendation.rationale),
            if (recommendation.dose != null && recommendation.dose!.isNotEmpty) ...[
              const SizedBox(height: 12),
              _Labelled(label: 'Dose', child: Text(recommendation.dose!)),
            ],
            if (recommendation.cautions.isNotEmpty) ...[
              const SizedBox(height: 12),
              _Labelled(
                label: 'Cautions',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final caution in recommendation.cautions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $caution'),
                      ),
                  ],
                ),
              ),
            ],
            if (recommendation.citations.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final citation in recommendation.citations)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${citation.fileName} #${citation.chunkIndex}',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PriorityChip extends StatelessWidget {
  const _PriorityChip({required this.priority});

  final Priority priority;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color) = switch (priority) {
      Priority.high => ('High', scheme.primary),
      Priority.medium => ('Medium', scheme.secondary),
      Priority.low => ('Low', scheme.outline),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _EvidenceLabel extends StatelessWidget {
  const _EvidenceLabel({required this.tier});

  final EvidenceTier tier;

  @override
  Widget build(BuildContext context) {
    // The corpus grades evidence in tiers; spelling out what each means keeps
    // a weak recommendation from reading like a strong one.
    final text = switch (tier) {
      EvidenceTier.tier1 => 'Tier 1 — well established',
      EvidenceTier.tier2 => 'Tier 2 — promising but limited',
      EvidenceTier.tier3 => 'Tier 3 — weak or inconsistent',
      EvidenceTier.unclear => 'Evidence not graded',
    };
    return Text(
      text,
      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
    );
  }
}

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Theme.of(context).colorScheme.outline,
          ),
        ),
        const SizedBox(height: 4),
        child,
      ],
    );
  }
}

class _NotCovered extends StatelessWidget {
  const _NotCovered({required this.items});

  final List<NotCoveredItem> items;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.info_outline, size: 18),
                const SizedBox(width: 8),
                Text(
                  'Not covered by these documents',
                  style: Theme.of(context)
                      .textTheme
                      .titleSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '• ${item.concern}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    // The detail carries the safety-relevant reasoning — why a
                    // dose is unsafe, when to see a doctor — so it is shown,
                    // not tucked behind a tap.
                    if (item.detail.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 12, top: 2),
                        child: Text(
                          item.detail,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Disclaimer extends StatelessWidget {
  const _Disclaimer();

  @override
  Widget build(BuildContext context) {
    return Text(
      'These suggestions summarise research documents, not personal medical '
      'advice. Talk to a doctor or pharmacist before starting a supplement, '
      'especially if you take medication, are pregnant or breastfeeding, or '
      'have an existing condition.',
      style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.outline),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({required this.error, required this.onRetry});

  final ApiError error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: Theme.of(context).colorScheme.error),
            const SizedBox(height: 16),
            Text(error.message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}
