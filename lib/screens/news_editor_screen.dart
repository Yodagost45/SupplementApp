import 'package:flutter/material.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../services/rag_api_client.dart';

/// Edits one news article.
///
/// For now this only loads the article and shows its title; the CSS box and
/// live preview come next.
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
        final article = snapshot.data;
        return Scaffold(
          appBar: AppBar(title: Text(article?.title ?? 'Article')),
          body: switch (snapshot) {
            AsyncSnapshot(hasError: true, :final error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, size: 48),
                      const SizedBox(height: 16),
                      Text(
                        error is ApiError ? error.message : '$error',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(onPressed: _reload, child: const Text('Try again')),
                    ],
                  ),
                ),
              ),
            AsyncSnapshot(hasData: false) => const Center(child: CircularProgressIndicator()),
            _ => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    '${article!.title}\n\nThe editor is coming next.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
          },
        );
      },
    );
  }
}
