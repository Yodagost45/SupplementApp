import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../news/news_css.dart';
import '../services/rag_api_client.dart';
import 'news_editor_widgets.dart';

/// How long typing must pause before the preview restyles.
const kPreviewDebounce = Duration(milliseconds: 300);

/// Edits one news article: the CSS box at the top, and under it a live
/// preview of the article styled by that CSS, with a palette of the CSS's
/// selectors to drag onto it.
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
  late bool _published = widget.article.published;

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

  /// Saves everything. With [publish], also publishes or unpublishes, and
  /// leaves the flag as it was if that fails.
  Future<void> _save({bool? publish}) async {
    final draft = NewsArticleDraft(
      title: _title.text,
      css: _css.text,
      blocks: _blocks,
      published: publish ?? _published,
    );
    final problems = draft.problems();
    if (problems.isNotEmpty) {
      _report(problems.join('\n'), error: true);
      return;
    }

    setState(() => _saving = true);
    try {
      final saved = await widget.api.updateNews(widget.article.id, draft);
      if (!mounted) return;
      setState(() {
        _saved = saved.toDraft();
        _published = saved.published;
      });
      _report(switch (publish) {
        true => 'Published. Readers can see it in the News feed.',
        false => 'Unpublished. Readers can no longer see it.',
        null => 'Saved.',
      });
    } on ApiError catch (e) {
      _report(e.message, error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _insert(int index, NewsSelector selector) {
    setState(() => _blocks = [..._blocks]..insert(index, selector.toBlock()));
  }

  void _move(int from, int to) {
    setState(() {
      final blocks = [..._blocks];
      final block = blocks.removeAt(from);
      blocks.insert(from < to ? to - 1 : to, block);
      _blocks = blocks;
    });
  }

  Future<void> _editBlock(int index) async {
    final result = await showDialog<_BlockEdit>(
      context: context,
      builder: (context) => _BlockEditorDialog(
        block: _blocks[index],
        isFirst: index == 0,
        isLast: index == _blocks.length - 1,
      ),
    );
    if (result == null || !mounted) return;
    switch (result) {
      case _Replace(:final block):
        setState(() => _blocks = [..._blocks]..[index] = block);
      case _Delete():
        setState(() => _blocks = [..._blocks]..removeAt(index));
      case _MoveBy(:final offset):
        // Moving down one means dropping into the gap after the next block.
        _move(index, offset < 0 ? index + offset : index + offset + 1);
    }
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
              onPressed: dirty && !_saving ? () => _save() : null,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _published
                  ? OutlinedButton(
                      onPressed: _saving ? null : () => _save(publish: false),
                      child: const Text('Unpublish'),
                    )
                  : FilledButton(
                      onPressed: _saving ? null : () => _save(publish: true),
                      child: const Text('Publish'),
                    ),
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
                    style: const TextStyle(
                      fontFamily: 'RobotoMono',
                      fontFamilyFallback: ['monospace'],
                      fontSize: 14,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'CSS',
                      alignLabelWithHint: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  _CssProblems(parsed: _parsed),
                  const SizedBox(height: 16),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final article = Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _published ? 'Preview (published)' : 'Preview (draft)',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          EditableArticle(
                            css: _lastGood,
                            blocks: _blocks,
                            onInsert: _insert,
                            onMove: _move,
                            onTapBlock: _editBlock,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Tap a block to edit it. Long-press and drag to move it.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      );
                      if (constraints.maxWidth >= 760) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 196,
                              child: SelectorPalette(css: _lastGood, vertical: true),
                            ),
                            const SizedBox(width: 16),
                            Expanded(child: article),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectorPalette(css: _lastGood),
                          const SizedBox(height: 16),
                          article,
                        ],
                      );
                    },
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

/// What the block editor decided.
sealed class _BlockEdit {
  const _BlockEdit();
}

class _Replace extends _BlockEdit {
  const _Replace(this.block);
  final NewsBlock block;
}

class _Delete extends _BlockEdit {
  const _Delete();
}

class _MoveBy extends _BlockEdit {
  const _MoveBy(this.offset);
  final int offset;
}

/// Edits one block's text, or an image's URL, with delete and move buttons.
class _BlockEditorDialog extends StatefulWidget {
  const _BlockEditorDialog({required this.block, required this.isFirst, required this.isLast});

  final NewsBlock block;
  final bool isFirst;
  final bool isLast;

  @override
  State<_BlockEditorDialog> createState() => _BlockEditorDialogState();
}

class _BlockEditorDialogState extends State<_BlockEditorDialog> {
  late final _value = TextEditingController(
    text: widget.block.isImage ? widget.block.src ?? '' : widget.block.text,
  );

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  NewsBlock get _edited {
    final block = widget.block;
    final value = _value.text;
    return NewsBlock(
      tag: block.tag,
      className: block.className,
      text: block.isImage ? '' : value,
      src: block.isImage ? (value.trim().isEmpty ? null : value.trim()) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final block = widget.block;
    final problems = _edited.problems();
    final label = '${block.tag}${block.className == null ? '' : '.${block.className}'}';
    return AlertDialog(
      title: Text('Edit $label'),
      content: SizedBox(
        width: 480,
        child: TextField(
          key: const Key('block_value'),
          controller: _value,
          autofocus: true,
          minLines: block.isImage ? 1 : 3,
          maxLines: block.isImage ? 1 : 10,
          keyboardType: block.isImage ? TextInputType.url : TextInputType.multiline,
          decoration: InputDecoration(
            labelText: block.isImage ? 'Image URL (https://…)' : 'Text',
            helperText: block.isImage ? 'Leave empty to show a placeholder.' : null,
            errorText: problems.isEmpty ? null : problems.first,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Delete block',
              color: Theme.of(context).colorScheme.error,
              onPressed: () => Navigator.pop(context, const _Delete()),
            ),
            IconButton(
              icon: const Icon(Icons.arrow_upward),
              tooltip: 'Move up',
              onPressed: widget.isFirst ? null : () => Navigator.pop(context, const _MoveBy(-1)),
            ),
            IconButton(
              icon: const Icon(Icons.arrow_downward),
              tooltip: 'Move down',
              onPressed: widget.isLast ? null : () => Navigator.pop(context, const _MoveBy(1)),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: problems.isEmpty ? () => Navigator.pop(context, _Replace(_edited)) : null,
              child: const Text('Done'),
            ),
          ],
        ),
      ],
    );
  }
}
