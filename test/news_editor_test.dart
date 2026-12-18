import 'dart:convert';

import 'package:firebase_auth_flutterfire_ui/news/article_view.dart';
import 'package:firebase_auth_flutterfire_ui/news/default_css.dart';
import 'package:firebase_auth_flutterfire_ui/screens/news_editor_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rag_contracts/rag_contracts.dart';

/// A fake backend with one article, recording every PUT body.
class FakeBackend {
  FakeBackend(this.article);

  NewsArticle article;
  final List<NewsArticleDraft> puts = [];

  late final api = RagApiClient(
    baseUrl: Uri.parse('http://backend.test'),
    httpClient: MockClient((request) async {
      if (request.method == 'PUT') {
        final draft = NewsArticleDraft.fromJson(jsonDecode(request.body) as Map<String, dynamic>);
        puts.add(draft);
        article = NewsArticle(
          id: article.id,
          title: draft.title,
          css: draft.css,
          blocks: draft.blocks,
          published: draft.published,
        );
      }
      return http.Response(jsonEncode(article.toJson()), 200);
    }),
    idTokenProvider: () async => 'token',
  );
}

/// The colour [text] is drawn in inside the preview, following inherited styles.
Color? colourOf(WidgetTester tester, String text) {
  final frame = find.byKey(const Key('action_frame'));
  for (final rich in tester.widgetList<RichText>(
    find.descendant(of: frame, matching: find.byType(RichText)),
  )) {
    Color? found;
    void visit(InlineSpan span, TextStyle inherited) {
      if (found != null || span is! TextSpan) return;
      final style = inherited.merge(span.style);
      if (span.text == text) {
        found = style.color;
        return;
      }
      for (final child in span.children ?? const <InlineSpan>[]) {
        visit(child, style);
      }
    }

    visit(rich.text, const TextStyle());
    if (found != null) return found;
  }
  return null;
}

/// The text of every block in the preview, top to bottom.
List<String> blockTexts(WidgetTester tester) {
  final texts = <String>[];
  for (var i = 0;; i++) {
    final block = find.byKey(ValueKey('block-$i'));
    if (block.evaluate().isEmpty) return texts;
    final view = find.descendant(of: block, matching: find.byType(ArticleBlockView));
    if (find.descendant(of: view, matching: find.byType(ImagePlaceholder)).evaluate().isNotEmpty) {
      texts.add('<image>');
      continue;
    }
    final rich = find.descendant(of: view, matching: find.byType(RichText));
    texts.add(tester.widgetList<RichText>(rich).map((r) => r.text.toPlainText()).join().trim());
  }
}

/// Drags [from] and lets go at [to].
Future<void> dragTo(WidgetTester tester, Finder from, Offset to, {bool longPress = false}) async {
  final gesture = await tester.startGesture(tester.getCenter(from));
  if (longPress) await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
  await gesture.moveBy(const Offset(0, 20));
  await tester.pump();
  await gesture.moveTo(to);
  await tester.pump();
  await gesture.moveTo(to + const Offset(0, 1));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

Offset topOf(WidgetTester tester, Finder finder) => tester.getTopLeft(finder) + const Offset(40, 3);
Offset bottomOf(WidgetTester tester, Finder finder) =>
    tester.getBottomLeft(finder) + const Offset(40, -3);

Future<void> typeCss(WidgetTester tester, String css) async {
  await tester.enterText(find.byKey(const Key('css_input')), css);
  await tester.pump(kPreviewDebounce + const Duration(milliseconds: 50));
  await tester.pumpAndSettle();
}

/// Opens the editor from a launcher page, so popping it has somewhere to go.
Future<void> pumpEditor(WidgetTester tester, FakeBackend backend) async {
  tester.view.physicalSize = const Size(1000, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => NewsEditorScreen(api: backend.api, articleId: backend.article.id),
            ),
          ),
          child: const Text('launch'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('launch'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the title, the CSS box and an empty preview', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: kDefaultNewsCss));
    await pumpEditor(tester, backend);

    expect(find.text('Vitamin D'), findsWidgets);
    expect(find.text(kDefaultNewsCss), findsOneWidget);
    expect(find.text('Drag a tag here to start the article.'), findsOneWidget);
    expect(find.text('Preview (draft)'), findsOneWidget);
  });

  testWidgets('typing CSS restyles the preview after a pause', (tester) async {
    final backend = FakeBackend(const NewsArticle(
      id: 'a',
      title: 'Vitamin D',
      css: 'p { color: #ff0000; }',
      blocks: [NewsBlock(tag: 'p', text: 'Hello')],
    ));
    await pumpEditor(tester, backend);
    expect(colourOf(tester, 'Hello'), const Color(0xffff0000));

    await tester.enterText(find.byKey(const Key('css_input')), 'p { color: #0000ff; }');
    await tester.pump(const Duration(milliseconds: 100));
    expect(colourOf(tester, 'Hello'), const Color(0xffff0000), reason: 'still typing');

    await tester.pump(kPreviewDebounce);
    await tester.pumpAndSettle();
    expect(colourOf(tester, 'Hello'), const Color(0xff0000ff));
  });

  testWidgets('a syntax error is shown and the last good styles stay', (tester) async {
    final backend = FakeBackend(const NewsArticle(
      id: 'a',
      title: 'Vitamin D',
      css: 'p { color: #ff0000; }',
      blocks: [NewsBlock(tag: 'p', text: 'Hello')],
    ));
    await pumpEditor(tester, backend);

    await typeCss(tester, 'p { color: #0000ff; }\nh1 { color: ; ');

    expect(find.textContaining('The preview keeps the last styles that worked.'), findsWidgets);
    expect(colourOf(tester, 'Hello'), const Color(0xffff0000));
  });

  testWidgets('unsupported CSS gets a warning', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: ''));
    await pumpEditor(tester, backend);

    await typeCss(tester, 'div { display: grid; }');

    expect(find.textContaining('"display: grid" is not supported'), findsOneWidget);
  });

  testWidgets('Save is enabled only with changes, and sends the edited article', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: 'p {}'));
    await pumpEditor(tester, backend);

    IconButton save() => tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.save_outlined));
    expect(save().onPressed, isNull);

    await typeCss(tester, 'p { color: green; }');
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();

    expect(backend.puts.single.css, 'p { color: green; }');
    expect(backend.puts.single.title, 'Vitamin D');
    expect(find.text('Saved.'), findsOneWidget);
    expect(find.text('Unsaved changes'), findsNothing);
    expect(save().onPressed, isNull);
  });

  testWidgets('leaving with unsaved changes asks first', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: ''));
    await pumpEditor(tester, backend);

    await typeCss(tester, 'h1 { color: red; }');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard unsaved changes?'), findsOneWidget);

    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('css_input')), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('launch'), findsOneWidget);
    expect(backend.puts, isEmpty);
  });

  testWidgets('leaving without changes does not ask', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: ''));
    await pumpEditor(tester, backend);

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('launch'), findsOneWidget);
  });

  group('palette and drag and drop', () {
    const css = 'h1 { color: #111111; }\np { color: #222222; }\n.callout { padding: 8px; }\nimg {}';

    testWidgets('offers one chip per selector', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css));
      await pumpEditor(tester, backend);

      for (final label in ['h1', 'p', '.callout', 'img']) {
        expect(find.byKey(ValueKey('chip-$label')), findsOneWidget, reason: label);
      }
      expect(find.text('Drag a tag here to start the article.'), findsOneWidget);
    });

    testWidgets('the palette follows the CSS as it changes', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css));
      await pumpEditor(tester, backend);

      await typeCss(tester, 'h2 { color: red; } .note {}');

      expect(find.byKey(const ValueKey('chip-h1')), findsNothing);
      expect(find.byKey(const ValueKey('chip-h2')), findsOneWidget);
      expect(find.byKey(const ValueKey('chip-.note')), findsOneWidget);
    });

    testWidgets('dropping chips builds the article, styled, with "text" placeholders',
        (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css));
      await pumpEditor(tester, backend);
      final end = find.byKey(const Key('article_end'));

      await dragTo(tester, find.byKey(const ValueKey('chip-h1')), tester.getCenter(end));
      await dragTo(tester, find.byKey(const ValueKey('chip-.callout')), tester.getCenter(end));
      await dragTo(tester, find.byKey(const ValueKey('chip-img')), tester.getCenter(end));

      expect(blockTexts(tester), ['text', 'text', '<image>']);
      expect(colourOf(tester, 'text'), const Color(0xff111111));
      expect(find.text('Image'), findsOneWidget, reason: 'placeholder image');

      await tester.tap(find.byTooltip('Save'));
      await tester.pumpAndSettle();
      expect(backend.puts.single.blocks, const [
        NewsBlock(tag: 'h1', text: 'text'),
        NewsBlock(tag: 'div', className: 'callout', text: 'text'),
        NewsBlock(tag: 'img'),
      ]);
    });

    testWidgets('a drop on empty page space under a short article adds to the end',
        (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css, blocks: [
        NewsBlock(tag: 'h1', text: 'Title'),
      ]));
      await pumpEditor(tester, backend);

      // The bottom padding of the page, below every block and the end strip.
      final page = find.byKey(const Key('action_frame'));
      await dragTo(tester, find.byKey(const ValueKey('chip-p')), bottomOf(tester, page));

      expect(blockTexts(tester), ['Title', 'text']);
    });

    testWidgets('a drop on the top half of a block goes above it, the bottom half below',
        (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css, blocks: [
        NewsBlock(tag: 'h1', text: 'Title'),
        NewsBlock(tag: 'p', text: 'Body'),
      ]));
      await pumpEditor(tester, backend);

      await dragTo(
        tester,
        find.byKey(const ValueKey('chip-p')),
        topOf(tester, find.byKey(const ValueKey('block-0'))),
      );
      expect(blockTexts(tester), ['text', 'Title', 'Body']);

      await dragTo(
        tester,
        find.byKey(const ValueKey('chip-.callout')),
        bottomOf(tester, find.byKey(const ValueKey('block-1'))),
      );
      expect(blockTexts(tester), ['text', 'Title', 'text', 'Body']);
    });

    testWidgets('long-press and drag moves a block', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: css, blocks: [
        NewsBlock(tag: 'h1', text: 'One'),
        NewsBlock(tag: 'p', text: 'Two'),
        NewsBlock(tag: 'p', text: 'Three'),
      ]));
      await pumpEditor(tester, backend);

      await dragTo(
        tester,
        find.byKey(const ValueKey('block-0')),
        bottomOf(tester, find.byKey(const ValueKey('block-2'))),
        longPress: true,
      );

      expect(blockTexts(tester), ['Two', 'Three', 'One']);
    });
  });

  group('editing a block', () {
    const blocks = [
      NewsBlock(tag: 'h1', text: 'One'),
      NewsBlock(tag: 'p', text: 'Two'),
    ];

    testWidgets('tap to change its text', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: 'h1 {} p {}', blocks: blocks));
      await pumpEditor(tester, backend);

      await tester.tap(find.byKey(const ValueKey('block-1')));
      await tester.pumpAndSettle();
      expect(find.text('Edit p'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('block_value')), 'Vitamin D helps');
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(blockTexts(tester), ['One', 'Vitamin D helps']);
    });

    testWidgets('delete and move from the edit dialog', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: 'h1 {} p {}', blocks: [
        ...blocks,
        NewsBlock(tag: 'p', text: 'Three'),
      ]));
      await pumpEditor(tester, backend);

      await tester.tap(find.byKey(const ValueKey('block-0')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.arrow_upward)).onPressed,
        isNull,
        reason: 'the first block cannot move up',
      );
      await tester.tap(find.byTooltip('Move down'));
      await tester.pumpAndSettle();
      expect(blockTexts(tester), ['Two', 'One', 'Three']);

      await tester.tap(find.byKey(const ValueKey('block-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move up'));
      await tester.pumpAndSettle();
      expect(blockTexts(tester), ['Two', 'Three', 'One']);

      await tester.tap(find.byKey(const ValueKey('block-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete block'));
      await tester.pumpAndSettle();
      expect(blockTexts(tester), ['Three', 'One']);
    });

    testWidgets('an image takes an https URL, and refuses anything else', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: 'img {}', blocks: [
        NewsBlock(tag: 'img'),
      ]));
      await pumpEditor(tester, backend);

      await tester.tap(find.byKey(const ValueKey('block-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('block_value')), 'http://example.com/a.png');
      await tester.pump();
      expect(find.text('The image URL must start with https://.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Done')).onPressed, isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Image'), findsOneWidget, reason: 'still the placeholder');
    });

    testWidgets('a block whose CSS was removed stays, marked', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: '.callout {}', blocks: [
        NewsBlock(tag: 'div', className: 'callout', text: 'Note'),
      ]));
      await pumpEditor(tester, backend);
      expect(find.text('No CSS for div.callout'), findsNothing);

      await typeCss(tester, 'h1 {}');

      expect(blockTexts(tester), ['Note']);
      expect(find.text('No CSS for div.callout'), findsOneWidget);
    });
  });

  group('publishing', () {
    testWidgets('Publish saves with published on, and Unpublish turns it off', (tester) async {
      final backend = FakeBackend(const NewsArticle(id: 'a', title: 'V', css: 'p {}'));
      await pumpEditor(tester, backend);
      expect(find.text('Preview (draft)'), findsOneWidget);

      await typeCss(tester, 'p { color: green; }');
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();

      expect(backend.puts.last.published, isTrue);
      expect(backend.puts.last.css, 'p { color: green; }', reason: 'unsaved edits go too');
      expect(find.textContaining('Published. Readers can see it'), findsOneWidget);
      expect(find.text('Preview (published)'), findsOneWidget);
      expect(find.text('Unsaved changes'), findsNothing);

      await tester.tap(find.text('Unpublish'));
      await tester.pumpAndSettle();
      expect(backend.puts.last.published, isFalse);
      expect(find.text('Publish'), findsOneWidget);
    });
  });

  testWidgets('on a phone-width screen the palette sits above the article', (tester) async {
    final backend = FakeBackend(const NewsArticle(
      id: 'a',
      title: 'V',
      css: kDefaultNewsCss,
      blocks: [NewsBlock(tag: 'h1', text: 'Title')],
    ));
    await pumpEditor(tester, backend);
    tester.view.physicalSize = const Size(400, 3000);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final chip = tester.getTopLeft(find.byKey(const ValueKey('chip-h1')));
    final frame = tester.getTopLeft(find.byKey(const Key('action_frame')));
    expect(chip.dy, lessThan(frame.dy));
  });
}
