import 'dart:convert';

import 'package:firebase_auth_flutterfire_ui/news/default_css.dart';
import 'package:firebase_auth_flutterfire_ui/screens/news_editor_screen.dart';
import 'package:firebase_auth_flutterfire_ui/services/rag_api_client.dart';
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
    expect(find.text('This article is empty.'), findsOneWidget);
    expect(find.text('Preview'), findsOneWidget);
  });

  testWidgets('sample blocks fill the preview with one block per selector', (tester) async {
    final backend = FakeBackend(const NewsArticle(id: 'a', title: 'Vitamin D', css: kDefaultNewsCss));
    await pumpEditor(tester, backend);

    await tester.tap(find.text('Add sample blocks'));
    await tester.pumpAndSettle();

    expect(find.text('This article is empty.'), findsNothing);
    expect(find.text('Add sample blocks'), findsNothing);
    // h1, h2, p and .callout say "text"; the image has none.
    expect(
      find.descendant(
        of: find.byKey(const Key('action_frame')),
        matching: find.textContaining('text', findRichText: true),
      ),
      findsWidgets,
    );
    expect(colourOf(tester, 'text'), isNotNull);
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
}
