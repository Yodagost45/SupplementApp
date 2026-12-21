import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../news/default_css.dart';
import '../services/rag_api_client.dart';
import 'news_editor_screen.dart';

/// Lists every news article, drafts included, with create, edit and delete.
///
/// Reachable only when `/me` reports an admin, but that gate is cosmetic: the
/// backend refuses a non-admin regardless, and this screen shows the refusal.
class AdminNewsScreen extends StatefulWidget {
  const AdminNewsScreen({super.key, required this.api, this.now});

  /// Borrowed from the screen that pushed this one; not closed here.
  final RagApiClient api;

  /// For "Edited today" and friends. Null means the real clock; tests pass
  /// a fixed one.
  final DateTime Function()? now;

  @override
  State<AdminNewsScreen> createState() => _AdminNewsScreenState();
}

class _AdminNewsScreenState extends State<AdminNewsScreen> {
  late Future<NewsListResponse> _list = widget.api.listNews();
  bool _busy = false;

  void _reload() {
    setState(() {
      _list = widget.api.listNews();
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

  Future<void> _openEditor(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (context) => NewsEditorScreen(api: widget.api, articleId: id)),
    );
    // Whatever was renamed, published or saved should show on return.
    if (mounted) _reload();
  }

  Future<void> _createArticle() async {
    final title = await showDialog<String>(
      context: context,
      builder: (context) => const _NewArticleDialog(),
    );
    if (title == null) return;

    setState(() => _busy = true);
    try {
      final article = await widget.api.createNews(
        NewsArticleDraft(title: title, css: kDefaultNewsCss),
      );
      if (!mounted) return;
      setState(() => _busy = false);
      await _openEditor(article.id);
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmDelete(NewsArticleSummary article) async {
    final name = _displayTitle(article);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: Text(
          article.published
              ? 'Readers will no longer see this article. This cannot be undone.'
              : 'This draft will be removed. This cannot be undone.',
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
      await widget.api.deleteNews(article.id);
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
        title: const Text('Edit news'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _reload,
            tooltip: 'Reload',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _createArticle,
        icon: const Icon(Icons.add),
        label: const Text('New article'),
      ),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: FutureBuilder<NewsListResponse>(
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

                final articles = snapshot.data!.articles;
                if (articles.isEmpty) {
                  return const _Message(
                    icon: Icons.newspaper_outlined,
                    text: 'No articles yet. Create one, then publish it to show '
                        'it in the News feed.',
                  );
                }

                final now = (widget.now ?? DateTime.now)();
                return ListView.separated(
                  // Clear of the floating button.
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: articles.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final article = articles[i];
                    return ListTile(
                      leading: const Icon(Icons.article_outlined),
                      title: Text(_displayTitle(article)),
                      subtitle: Row(
                        children: [
                          _StatusLabel(published: article.published),
                          if (article.updatedAt case final updatedAt?) ...[
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Edited ${describeEditDate(updatedAt, now)}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                      onTap: _busy ? null : () => _openEditor(article.id),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: 'Delete',
                        onPressed: _busy ? null : () => _confirmDelete(article),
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

/// "today", "yesterday", or "18 Dec 2026", in local time.
String describeEditDate(DateTime when, DateTime now) {
  final local = when.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(now.year, now.month, now.day);
  final daysAgo = today.difference(day).inDays;
  if (daysAgo == 0) return 'today';
  if (daysAgo == 1) return 'yesterday';
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

String _displayTitle(NewsArticleSummary article) =>
    article.title.trim().isEmpty ? 'Untitled article' : article.title;

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.published});

  final bool published;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: published ? scheme.primaryContainer : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        published ? 'Published' : 'Draft',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: published ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
            ),
      ),
    );
  }
}

/// Asks for the new article's title. Pops the trimmed title, or null.
class _NewArticleDialog extends StatefulWidget {
  const _NewArticleDialog();

  @override
  State<_NewArticleDialog> createState() => _NewArticleDialogState();
}

class _NewArticleDialogState extends State<_NewArticleDialog> {
  final _title = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _title.text.trim();
    if (title.isEmpty) return;
    Navigator.pop(context, title);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New article'),
        content: TextField(
          controller: _title,
          autofocus: true,
          maxLength: kMaxNewsTitleLength,
          decoration: const InputDecoration(labelText: 'Title'),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          onChanged: (_) => setState(() {}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _title.text.trim().isEmpty ? null : _submit,
            child: const Text('Create'),
          ),
        ],
      );
}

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
