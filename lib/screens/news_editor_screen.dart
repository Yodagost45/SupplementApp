import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../news/article_html.dart';
import '../news/news_css.dart';
import '../services/rag_api_client.dart';

/// How long typing must pause before the preview restyles.
const kPreviewDebounce = Duration(milliseconds: 300);

/// Edits one news article: the CSS box at the top, and under it a live
/// preview of the article styled by that CSS.
class NewsEditorScreen extends StatefulWidget {
  const NewsEditorScreen({super.key, required this.api, required this.articleId});

  /// Borrowed from the screen that pushed this one; not closed here.
  final RagApiClient api;
  final String articleId;

  @override
  State<NewsEditorScreen> createState() => _NewsEditorScreenState();
}

class _NewsEditorScreenState extends State<NewsEditorScreen> {
  late Future<NewsArticle> _article = widget.api.getNews(widget.articleId);

  void _reload() {
    setState(() {
      _article = widget.api.getNews(widget.articleId);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<NewsArticle>(
      future: _article,
      builder: (context, snapshot) {
        if (snapshot.data case final article?) {
          return _Editor(api: widget.api, article: article);
        }
        return Scaffold(
          appBar: AppBar(title: const Text('Article')),
          body: snapshot.hasError
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline, size: 48),
                        const SizedBox(height: 16),
                        Text(
                          switch (snapshot.error) {
                            final ApiError e => e.message,
                            final e => '$e',
                          },
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                      ],
                    ),
                  ),
                )
              : const Center(child: CircularProgressIndicator()),
        );
      },
    );
  }
}

class _Editor extends StatefulWidget {
  const _Editor({required this.api, required this.article});

  final RagApiClient api;
  final NewsArticle article;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _title = TextEditingController(text: widget.article.title);
  late final _css = TextEditingController(text: widget.article.css);
  late List<NewsBlock> _blocks = widget.article.blocks;
  // Publishing arrives with the palette; until then this is only carried through saves.
  late final bool _published = widget.article.published;

  /// What the server last confirmed, to tell whether there is anything to
  /// save.
  late NewsArticleDraft _saved = widget.article.toDraft();

  /// The CSS as of the last pause in typing.
  late ParsedNewsCss _parsed = parseNewsCss(_css.text);

  /// The newest parse without syntax errors. The preview uses this, so a
  /// half-typed rule does not make the article flicker unstyled.
  late ParsedNewsCss _lastGood = _parsed;

  Timer? _debounce;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_changed);
    _css.addListener(_cssChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _title.dispose();
    _css.dispose();
    super.dispose();
  }

  NewsArticleDraft get _draft => NewsArticleDraft(
        title: _title.text,
        css: _css.text,
        blocks: _blocks,
        published: _published,
      );

  bool get _dirty {
    final draft = _draft;
    return draft.title.trim() != _saved.title.trim() ||
        draft.css != _saved.css ||
        draft.published != _saved.published ||
        !_sameBlocks(draft.blocks, _saved.blocks);
  }

  void _changed() => setState(() {});

  void _cssChanged() {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(kPreviewDebounce, () {
      if (!mounted) return;
      setState(() {
        _parsed = parseNewsCss(_css.text);
        if (!_parsed.hasErrors) _lastGood = _parsed;
      });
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

  Future<void> _save() async {
    final draft = _draft;
    final problems = draft.problems();
    if (problems.isNotEmpty) {
      _report(problems.join('\n'), error: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final saved = await widget.api.updateNews(widget.article.id, draft);
      if (!mounted) return;
      setState(() => _saved = saved.toDraft());
      _report('Saved.');
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Temporary, until blocks can be dragged on: one block per palette chip,
  /// so the preview has something to show.
  void _addSampleBlocks() {
    setState(() {
      _blocks = [for (final selector in _lastGood.palette) selector.toBlock()];
    });
  }

  Future<bool> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard unsaved changes?'),
        content: const Text('Your changes to this article have not been saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  @override
  Widget build(BuildContext context) {
    final dirty = _dirty;
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final navigator = Navigator.of(context);
        if (await _confirmDiscard()) navigator.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_title.text.trim().isEmpty ? 'Untitled article' : _title.text.trim()),
          actions: [
            if (dirty)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: Center(child: Text('Unsaved changes')),
              ),
            IconButton(
              icon: const Icon(Icons.save_outlined),
              tooltip: 'Save',
              onPressed: dirty && !_saving ? _save : null,
            ),
          ],
        ),
        body: Column(
          children: [
            if (_saving) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: _title,
                    maxLength: kMaxNewsTitleLength,
                    decoration: const InputDecoration(
                      labelText: 'Title',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('css_input'),
                    controller: _css,
                    minLines: 12,
                    maxLines: 12,
                    keyboardType: TextInputType.multiline,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
                    decoration: const InputDecoration(
                      labelText: 'CSS',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  _CssProblems(parsed: _parsed),
                  const SizedBox(height: 16),
                  Text('Preview', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  ActionFrame(css: _lastGood, blocks: _blocks),
                  if (_blocks.isEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _lastGood.palette.isEmpty ? null : _addSampleBlocks,
                        icon: const Icon(Icons.auto_awesome_outlined),
                        label: const Text('Add sample blocks'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The finished article as readers will see it: the `action_frame`.
class ActionFrame extends StatelessWidget {
  const ActionFrame({super.key, required this.css, required this.blocks});

  final ParsedNewsCss css;
  final List<NewsBlock> blocks;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('action_frame'),
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 160),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        // Articles are written for a white page, whatever the app's theme.
        color: Colors.white,
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: blocks.isEmpty
          ? const Center(
              child: Text(
                'This article is empty.',
                style: TextStyle(color: Colors.black54),
              ),
            )
          : HtmlWidget(
              articleToHtml(css, blocks),
              textStyle: const TextStyle(color: Colors.black, fontSize: 16),
            ),
    );
  }
}

/// Syntax errors in red, and what the renderer will ignore in amber.
class _CssProblems extends StatelessWidget {
  const _CssProblems({required this.parsed});

  final ParsedNewsCss parsed;

  @override
  Widget build(BuildContext context) {
    if (parsed.errors.isEmpty && parsed.unsupported.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final error in parsed.errors)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline, size: 18, color: scheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$error. The preview keeps the last styles that worked.',
                      style: TextStyle(color: scheme.error),
                    ),
                  ),
                ],
              ),
            ),
          for (final problem in parsed.unsupported)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.amber.shade100,
                border: Border.all(color: Colors.amber.shade700),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: Colors.amber.shade900),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text('$problem', style: const TextStyle(color: Colors.black87)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

bool _sameBlocks(List<NewsBlock> a, List<NewsBlock> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
