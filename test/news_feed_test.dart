
import 'package:firebase_auth_flutterfire_ui/screens/news_feed_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/news_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'copy_all.dart';

final now = DateTime(2026, 12, 18, 20);

final vitaminD = NewsArticle(
  id: 'a',
  title: 'Vitamin D in winter',
  css: 'p { color: #2e7d32; }',
  published: true,
  updatedAt: now,
  blocks: const [
    NewsBlock(tag: 'h1', text: 'Vitamin D in winter'),
    NewsBlock(tag: 'p', text: 'The sun is too low from October to March.'),
    NewsBlock(tag: 'div', className: 'callout', text: '10 micrograms a day.'),
  ],
);

Future<void> pumpFeed(WidgetTester tester, PublishedNewsLoader load) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: NewsFeedScreen(load: load, now: () => now)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists published articles with a preview line and date', (tester) async {
    await pumpFeed(tester, () async => [
          vitaminD,
          NewsArticle(
            id: 'b',
            title: 'Magnesium myths',
            published: true,
            updatedAt: DateTime(2026, 12, 2),
            blocks: const [NewsBlock(tag: 'h2', text: 'Not a cure-all')],
          ),
        ]);

    expect(find.text('Vitamin D in winter'), findsOneWidget);
    expect(find.text('The sun is too low from October to March.'), findsOneWidget);
    expect(find.text('Updated today'), findsOneWidget);
    expect(find.text('Magnesium myths'), findsOneWidget);
    expect(find.text('Not a cure-all'), findsOneWidget, reason: 'no p, so the first text');
    expect(find.text('Updated 2 Dec 2026'), findsOneWidget);
  });

  testWidgets('opens an article styled by its own CSS', (tester) async {
    await pumpFeed(tester, () async => [vitaminD]);

    await tester.tap(find.text('Vitamin D in winter'));
    await tester.pumpAndSettle();

    expect(find.byType(NewsArticleScreen), findsOneWidget);
    final paragraph = tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere((r) => r.text.toPlainText().contains('The sun is too low'));
    Color? colour;
    void visit(InlineSpan span, TextStyle inherited) {
      if (span is! TextSpan || colour != null) return;
      final style = inherited.merge(span.style);
      if (span.text?.contains('The sun is too low') ?? false) colour = style.color;
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }

    visit(paragraph.text, const TextStyle());
    expect(colour, const Color(0xff2e7d32));
    expect(find.textContaining('10 micrograms a day.', findRichText: true), findsOneWidget);
  });

  testWidgets('an article can be copied, keeping its paragraph breaks', (tester) async {
    const article = NewsArticle(
      id: 'zinc',
      title: 'Zinc',
      blocks: [
        NewsBlock(tag: 'h1', text: 'Benefits of zinc'),
        NewsBlock(tag: 'p', text: 'Zinc helps.'),
        NewsBlock(tag: 'p', text: 'Eat nuts.'),
      ],
    );
    await tester.pumpWidget(const MaterialApp(home: NewsArticleScreen(article: article)));
    await tester.pumpAndSettle();

    final copied =
        await copyAll(tester, find.textContaining('Zinc helps.', findRichText: true));

    expect(copied, 'Benefits of zinc\n\nZinc helps.\n\nEat nuts.');
  });

  testWidgets('says so when nothing is published', (tester) async {
    await pumpFeed(tester, () async => const []);

    expect(find.text('No news yet. Check back soon.'), findsOneWidget);
  });

  testWidgets('a failed load can be retried', (tester) async {
    var calls = 0;
    await pumpFeed(tester, () async {
      calls++;
      if (calls == 1) throw Exception('offline');
      return [vitaminD];
    });

    expect(find.textContaining("Couldn't load the news"), findsOneWidget);
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Vitamin D in winter'), findsOneWidget);
  });

  testWidgets('pull to refresh loads again', (tester) async {
    var articles = <NewsArticle>[];
    await pumpFeed(tester, () async => articles);
    expect(find.text('No news yet. Check back soon.'), findsOneWidget);

    articles = [vitaminD];
    await tester.fling(find.text('No news yet. Check back soon.'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();

    expect(find.text('Vitamin D in winter'), findsOneWidget);
  });

  testWidgets('the Refresh button loads again, for a mouse on web', (tester) async {
    var articles = [vitaminD];
    await pumpFeed(tester, () async => articles);
    expect(find.text('Vitamin D in winter'), findsOneWidget);

    articles = [];
    await tester.tap(find.byTooltip('Refresh'));
    await tester.pumpAndSettle();

    expect(find.text('Vitamin D in winter'), findsNothing);
    expect(find.text('No news yet. Check back soon.'), findsOneWidget);
  });

  test('previewText prefers a paragraph and skips images and blanks', () {
    const article = NewsArticle(id: 'x', title: 'x', blocks: [
      NewsBlock(tag: 'img'),
      NewsBlock(tag: 'h1', text: 'Heading'),
      NewsBlock(tag: 'p', text: '  '),
      NewsBlock(tag: 'p', text: 'Body'),
    ]);
    expect(previewText(article), 'Body');
    expect(previewText(const NewsArticle(id: 'y', title: 'y')), isNull);
  });
}
