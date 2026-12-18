import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

T reencode<T>(Object value, T Function(Map<String, dynamic>) parse) =>
    parse(jsonDecode(jsonEncode(value)) as Map<String, dynamic>);

void main() {
  group('NewsBlock.problems', () {
    test('accepts a plain text block, a class block and an image', () {
      expect(const NewsBlock(tag: 'h1', text: 'text').problems(), isEmpty);
      expect(const NewsBlock(tag: 'div', className: 'callout', text: 'text').problems(), isEmpty);
      expect(const NewsBlock(tag: 'img').problems(), isEmpty);
      expect(const NewsBlock(tag: 'img', src: 'https://example.com/a.png').problems(), isEmpty);
    });

    test('refuses tags outside the allowed set', () {
      expect(const NewsBlock(tag: 'script').problems().single, contains('"script"'));
      expect(const NewsBlock(tag: 'iframe').problems(), isNotEmpty);
    });

    test('refuses class names with spaces, quotes or a leading digit', () {
      for (final name in ['two words', 'a"b', '1st', 'a.b']) {
        expect(NewsBlock(tag: 'div', className: name).problems(), isNotEmpty, reason: name);
      }
      expect(const NewsBlock(tag: 'div', className: 'pull-quote_2').problems(), isEmpty);
    });

    test('only allows https image sources, and only on images', () {
      expect(const NewsBlock(tag: 'img', src: 'http://example.com/a.png').problems(), isNotEmpty);
      expect(const NewsBlock(tag: 'img', src: 'javascript:alert(1)').problems(), isNotEmpty);
      expect(const NewsBlock(tag: 'p', src: 'https://example.com/a.png').problems(), isNotEmpty);
    });

    test('caps the text length', () {
      final long = NewsBlock(tag: 'p', text: 'x' * (kMaxNewsBlockTextLength + 1));
      expect(long.problems(), isNotEmpty);
    });
  });

  group('NewsArticleDraft.problems', () {
    test('needs a title', () {
      expect(const NewsArticleDraft(title: '  ').problems(), ['The article needs a title.']);
    });

    test('prefixes block problems with their position', () {
      const draft = NewsArticleDraft(
        title: 'Vitamin D',
        blocks: [NewsBlock(tag: 'p', text: 'ok'), NewsBlock(tag: 'script')],
      );
      expect(draft.problems().single, startsWith('Block 2: '));
    });

    test('caps the CSS length and block count', () {
      final draft = NewsArticleDraft(
        title: 'Long',
        css: 'p{}' * (kMaxNewsCssLength ~/ 3 + 1),
        blocks: List.filled(kMaxNewsBlocks + 1, const NewsBlock(tag: 'p')),
      );
      expect(draft.problems(), hasLength(2));
    });
  });

  group('JSON', () {
    const blocks = [
      NewsBlock(tag: 'h1', text: 'Vitamin D in winter'),
      NewsBlock(tag: 'div', className: 'callout', text: 'text'),
      NewsBlock(tag: 'img', src: 'https://example.com/sun.png'),
    ];

    test('a draft round-trips and trims its title', () {
      const draft = NewsArticleDraft(
        title: ' Vitamin D ',
        css: 'p { color: green; }',
        blocks: blocks,
        published: true,
      );
      final back = reencode(draft.toJson(), NewsArticleDraft.fromJson);
      expect(back.title, 'Vitamin D');
      expect(back.css, draft.css);
      expect(back.blocks, blocks);
      expect(back.published, isTrue);
    });

    test('an article round-trips with its dates', () {
      final article = NewsArticle(
        id: 'a1',
        title: 'Vitamin D',
        blocks: blocks,
        createdAt: DateTime.utc(2026, 12, 18, 9),
        updatedAt: DateTime.utc(2026, 12, 18, 10),
      );
      final back = reencode(article.toJson(), NewsArticle.fromJson);
      expect(back.blocks, blocks);
      expect(back.createdAt, article.createdAt);
      expect(back.updatedAt, article.updatedAt);
      expect(back.published, isFalse);
    });

    test('an image block carries no text, and blank fields read as null', () {
      expect(const NewsBlock(tag: 'img', text: 'ignored').toJson(), {'tag': 'img'});
      final block = NewsBlock.fromJson({'tag': 'p', 'className': ' ', 'src': ''});
      expect(block.className, isNull);
      expect(block.src, isNull);
    });

    test('a malformed block is an error rather than silently dropped', () {
      expect(
        () => NewsArticleDraft.fromJson({
          'title': 'x',
          'blocks': ['not a block'],
        }),
        throwsFormatException,
      );
    });

    test('the list response round-trips', () {
      final list = NewsListResponse(articles: [
        NewsArticleSummary(
          id: 'a1',
          title: 'Vitamin D',
          published: true,
          updatedAt: DateTime.utc(2026, 12, 18),
        ),
      ]);
      final back = reencode(list.toJson(), NewsListResponse.fromJson);
      expect(back.articles.single.title, 'Vitamin D');
      expect(back.articles.single.published, isTrue);
      expect(back.articles.single.updatedAt, DateTime.utc(2026, 12, 18));
    });
  });
}
