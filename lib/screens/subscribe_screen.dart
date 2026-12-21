import 'package:flutter/material.dart';

/// Where "subscribe" leads. A placeholder until subscriptions are built.
class SubscribeScreen extends StatelessWidget {
  const SubscribeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Subscribe')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.workspace_premium_outlined, size: 64, color: scheme.primary),
              const SizedBox(height: 16),
              Text(
                'Subscriptions are coming soon',
                textAlign: TextAlign.center,
                style: text.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Subscribers can generate personalised supplement results and '
                'see their calendar stats.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens [SubscribeScreen]. Widgets take this as a parameter so tests can
/// check that a non-subscriber was sent there.
void openSubscribeScreen(BuildContext context) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (context) => const SubscribeScreen()));
}

/// Shown in place of a subscriber-only feature.
class SubscribePrompt extends StatelessWidget {
  const SubscribePrompt({super.key, required this.message, this.onSubscribe = openSubscribeScreen});

  final String message;
  final void Function(BuildContext context) onSubscribe;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
      child: Column(
        children: [
          Icon(Icons.lock_outline, size: 48, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => onSubscribe(context),
            icon: const Icon(Icons.workspace_premium_outlined),
            label: const Text('Subscribe'),
          ),
        ],
      ),
    );
  }
}
