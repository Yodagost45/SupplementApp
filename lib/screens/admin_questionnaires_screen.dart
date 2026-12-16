import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/rag_api_client.dart';
import 'questionnaire_editor_screen.dart';

/// Lists every questionnaire, with edit and delete for each.
///
/// Reachable only when `/me` reports an admin, but that gate is cosmetic: the
/// backend refuses a non-admin regardless, and this screen shows the refusal.
class AdminQuestionnairesScreen extends StatefulWidget {
  const AdminQuestionnairesScreen({super.key, required this.api});

  /// Borrowed from the screen that pushed this one; not closed here.
  final RagApiClient api;

  @override
  State<AdminQuestionnairesScreen> createState() => _AdminQuestionnairesScreenState();
}

class _AdminQuestionnairesScreenState extends State<AdminQuestionnairesScreen> {
  late Future<QuestionnaireListResponse> _list = widget.api.listQuestionnaires();
  bool _busy = false;

  void _reload() {
    setState(() {
      _list = widget.api.listQuestionnaires();
    });
  }

  void _report(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _openEditor({String? id}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => QuestionnaireEditorScreen(api: widget.api, questionnaireId: id),
      ),
    );
    if (saved == true) {
      _report(id == null ? 'Questionnaire created.' : 'Questionnaire saved.');
      _reload();
    }
  }

  Future<void> _confirmDelete(QuestionnaireSummary questionnaire) async {
    final name = _displayTitle(questionnaire);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text(
          'Users will no longer see this questionnaire. Answers already given '
          'to it are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await widget.api.deleteQuestionnaire(questionnaire.id);
      _report('"$name" deleted.');
      _reload();
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Questionnaires'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _reload,
            tooltip: 'Reload',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('New questionnaire'),
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: FutureBuilder<QuestionnaireListResponse>(
              future: _list,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  return _Message(
                    icon: Icons.error_outline,
                    text: error is ApiError ? error.message : '$error',
                    action: OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }

                final questionnaires = snapshot.data!.questionnaires;
                if (questionnaires.isEmpty) {
                  return const _Message(
                    icon: Icons.quiz_outlined,
                    text: 'No questionnaires yet. Create one to make it '
                        'available on the home page.',
                  );
                }

                return ListView.separated(
                  // Clear of the floating button.
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: questionnaires.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final q = questionnaires[i];
                    return ListTile(
                      leading: const Icon(Icons.quiz_outlined),
                      title: Text(_displayTitle(q)),
                      subtitle: Text(
                        '${q.questionCount} question${q.questionCount == 1 ? '' : 's'}',
                      ),
                      onTap: _busy ? null : () => _openEditor(id: q.id),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined),
                            tooltip: 'Edit',
                            onPressed: _busy ? null : () => _openEditor(id: q.id),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete',
                            onPressed: _busy ? null : () => _confirmDelete(q),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _displayTitle(QuestionnaireSummary q) =>
    q.title.trim().isEmpty ? 'Untitled questionnaire' : q.title;

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48),
              const SizedBox(height: 16),
              Text(text, textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      );
}
