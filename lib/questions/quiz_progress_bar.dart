import 'package:flutter/material.dart';

/// How much of a questionnaire has been answered, pinned above the questions.
///
/// Tapping it calls [onTap], which jumps to the next unanswered question.
class QuizProgressBar extends StatelessWidget {
  const QuizProgressBar({
    super.key,
    required this.answered,
    required this.total,
    required this.onTap,
  });

  final int answered;
  final int total;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final complete = answered >= total;
    return Semantics(
      // The bar carries no visible count, so screen readers get it here.
      label: 'Questions answered',
      value: '$answered of $total',
      button: !complete,
      onTapHint: complete ? null : 'go to the next unanswered question',
      child: InkWell(
        onTap: complete ? null : onTap,
        child: Padding(
          // Taller than the bar itself, so it is easy to tap.
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: ExcludeSemantics(
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: total == 0 ? 0 : answered / total),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
