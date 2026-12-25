import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../news/article_view.dart';
import '../news/news_css.dart';
import '../services/news_repository.dart';
import '../widgets/copy_separated.dart';
import '../widgets/copyable_area.dart';
import 'admin_news_screen.dart' show describeEditDate;

/// The News feed tab: every published article, newest first.
///
/// Open to guests: articles are read straight from Firestore, whose rules
/// let anyone read a published one.
class NewsFeedScreen extends StatefulWidget {
  const NewsFeedScreen({super.key, this.load = fetchPublishedNews, this.now});

  /// Injectable so widget tests need no Firestore.
  final PublishedNewsLoader load;

  /// Null means the real clock.
  final DateTime Function()? now;

  @override
  State<NewsFeedScreen> createState() => _NewsFeedScreenState();
}

class _NewsFeedScreenState extends State<NewsFeedScreen> {
  late Future<List<NewsArticle>> _articles = widget.load();

  Future<void> _refresh() {
    final next = widget.load();
    setState(() {
      _articles = next;
    });
    // Errors show in the list; the spinner just needs to stop.
    return next.then((_) {}, onError: (_) {});
  }

  void _open(NewsArticle article) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (context) => NewsArticleScreen(article: article)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('News feed'),
        automaticallyImplyLeading: false,
        actions: [
          // Pull to refresh needs touch; a mouse on web can't drag a list.
          IconButton(onPressed: _refresh, tooltip: 'Refresh', icon: const Icon(Icons.refresh)),
        ],
      ),
      body: FutureBuilder<List<NewsArticle>>(
        future: _articles,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done && !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final Widget content;
          if (snapshot.hasError) {
            content = _Message(
              icon: Icons.cloud_off_outlined,
              text: "Couldn't load the news. Pull down to try again.",
              action: OutlinedButton(onPressed: _refresh, child: const Text('Try again')),
            );
          } else if (snapshot.data!.isEmpty) {
            content = const _Message(
              icon: Icons.newspaper_outlined,
              text: 'No news yet. Check back soon.',
            );
          } else {
            final articles = snapshot.data!;
            final now = (widget.now ?? DateTime.now)();
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(12),
                itemCount: articles.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, i) => _ArticleCard(
                  article: articles[i],
                  now: now,
                  onTap: () => _open(articles[i]),
                ),
              ),
            );
          }
          // Scrollable so pull to refresh works on the message too.
          return RefreshIndicator(
            onRefresh: _refresh,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(height: constraints.maxHeight, child: content),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The text a feed card previews: the first paragraph, or failing that the
/// first block with any text. Null when the article has none.
String? previewText(NewsArticle article) {
  String? firstWhere(bool Function(NewsBlock) test) {
    for (final block in article.blocks) {
      if (!block.isImage && block.text.trim().isNotEmpty && test(block)) {
        return block.text.trim();
      }
    }
    return null;
  }

  return firstWhere((b) => b.tag == 'p') ?? firstWhere((_) => true);
}

class _ArticleCard extends StatelessWidget {
  const _ArticleCard({required this.article, required this.now, required this.onTap});

  final NewsArticle article;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = previewText(article);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(article.title, style: theme.textTheme.titleMedium),
              if (preview != null) ...[
                const SizedBox(height: 6),
                Text(
                  preview,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
              if (article.updatedAt case final updatedAt?) ...[
                const SizedBox(height: 8),
                Text(
                  // Published articles are dated by their last edit.
                  'Updated ${describeEditDate(updatedAt, now)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.outline),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One article, full page, styled by its own CSS exactly as in the editor.
/// Readers can select and copy its text.
class NewsArticleScreen extends StatelessWidget {
  const NewsArticleScreen({super.key, required this.article});

  final NewsArticle article;

  @override
  Widget build(BuildContext context) {
    final css = parseNewsCss(article.css);
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(title: Text(article.title)),
      body: CopyableArea(
        child: SingleChildScrollView(
          child: Center(
            child: ConstrainedBox(
              // A readable line length on a wide browser window.
              constraints: const BoxConstraints(maxWidth: 760),
              child: CopySeparated(
                separator: '\n\n',
                child: ArticleView(css: css, blocks: article.blocks, framed: false),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
              Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 16),
              Text(text, textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      );
}
