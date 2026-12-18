import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth_flutterfire_ui/services/news_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

void main() {
  group('newsArticleFromFirestore', () {
    test('reads the document the backend writes', () {
      final article = newsArticleFromFirestore('abc', {
        'title': 'Vitamin D',
        'css': 'p { color: green; }',
        'blocks': [
          {'tag': 'h1', 'text': 'Vitamin D in winter'},
          {'tag': 'div', 'class_name': 'callout', 'text': 'text'},
          {'tag': 'img', 'src': 'https://example.com/sun.png'},
        ],
        'published': true,
        'created_at': Timestamp.fromDate(DateTime.utc(2026, 12, 1)),
        'updated_at': Timestamp.fromDate(DateTime.utc(2026, 12, 18)),
      });

      expect(article.id, 'abc');
      expect(article.title, 'Vitamin D');
      expect(article.css, 'p { color: green; }');
      expect(article.published, isTrue);
      expect(article.blocks, const [
        NewsBlock(tag: 'h1', text: 'Vitamin D in winter'),
        NewsBlock(tag: 'div', className: 'callout', text: 'text'),
        NewsBlock(tag: 'img', src: 'https://example.com/sun.png'),
      ]);
      expect(article.createdAt!.toUtc(), DateTime.utc(2026, 12, 1));
      expect(article.updatedAt!.toUtc(), DateTime.utc(2026, 12, 18));
    });

    test('a hand-edited document with odd fields still loads', () {
      final article = newsArticleFromFirestore('abc', {
        'title': 3,
        'blocks': ['not a block', {'text': 'no tag'}, {'tag': 'p'}],
        'published': 'yes',
        'updated_at': '2026-12-18',
      });

      expect(article.title, '');
      expect(article.css, '');
      expect(article.blocks, const [NewsBlock(tag: 'p')]);
      expect(article.published, isFalse);
      expect(article.updatedAt, isNull);
    });
  });
}
