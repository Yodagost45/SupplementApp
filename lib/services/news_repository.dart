import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// Loads the articles readers may see.
///
/// Injectable so screens can be tested without Firestore; production passes
/// [fetchPublishedNews]. Admin editing goes through `RagApiClient`'s `/news`
/// methods instead, which also see drafts.
typedef PublishedNewsLoader = Future<List<NewsArticle>> Function();

/// Reads every published `news_articles` document, newest edit first.
///
/// Read straight from Firestore, so guests can see the feed without the
/// backend. The query must filter on `published`: the security rules only
/// allow reading published articles, and Firestore refuses a query that
/// could return anything else. Sorted here rather than with `orderBy`, which
/// would need a composite index to be deployed.
Future<List<NewsArticle>> fetchPublishedNews() async {
  final snapshot = await FirebaseFirestore.instance
      .collection('news_articles')
      .where('published', isEqualTo: true)
      .get();

  final articles = [
    for (final doc in snapshot.docs) newsArticleFromFirestore(doc.id, doc.data()),
  ];
  final epoch = DateTime.fromMillisecondsSinceEpoch(0);
  articles.sort((a, b) => (b.updatedAt ?? epoch).compareTo(a.updatedAt ?? epoch));
  return articles;
}

/// Converts a `news_articles` document, as the backend writes it (snake_case
/// fields, Firestore timestamps), into a [NewsArticle].
///
/// Fields of the wrong type read as missing, and malformed blocks are
/// skipped, so one hand-edited document cannot break the whole feed.
NewsArticle newsArticleFromFirestore(String id, Map<String, dynamic> data) => NewsArticle(
      id: id,
      title: _string(data['title']) ?? '',
      css: _string(data['css']) ?? '',
      blocks: [
        if (data['blocks'] case final List<dynamic> blocks)
          for (final block in blocks)
            if (block is Map && _string(block['tag']) != null)
              NewsBlock(
                tag: _string(block['tag'])!,
                className: _string(block['class_name']),
                text: _string(block['text']) ?? '',
                src: _string(block['src']),
              ),
      ],
      published: data['published'] == true,
      createdAt: _date(data['created_at']),
      updatedAt: _date(data['updated_at']),
    );

String? _string(Object? value) => value is String && value.isNotEmpty ? value : null;

DateTime? _date(Object? value) => value is Timestamp ? value.toDate() : null;
