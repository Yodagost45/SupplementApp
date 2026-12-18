import 'package:firebase_auth_flutterfire_ui/news/article_html.dart';
import 'package:firebase_auth_flutterfire_ui/news/default_css.dart';
import 'package:firebase_auth_flutterfire_ui/news/news_css.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rag_contracts/rag_contracts.dart';

List<String> labels(ParsedNewsCss css) => [for (final s in css.palette) s.label];

void main() {
  group('the default CSS', () {
    final css = parseNewsCss(kDefaultNewsCss);

    test('parses cleanly with nothing unsupported', () {
      expect(css.errors, isEmpty);
      expect(css.unsupported, isEmpty);
    });

    test('offers h1, h2, p, img and .callout in the palette', () {
      expect(labels(css), ['h1', 'h2', 'p', 'img', '.callout']);
    });

    test('keeps the green paragraph text from the original request', () {
      expect(css.styleFor(const NewsBlock(tag: 'p'))['color'], 'green');
    });
  });

  group('the CSS from the original request', () {
    // Written as it was asked for, typo, stray semicolons and capitals included.
    const original = 'h1{};\nH2{};\nImg{};\nP{\ntext_colour: green\n};';
    final css = parseNewsCss(original);

    test('still yields a chip for every selector, lower-cased', () {
      expect(labels(css), ['h1', 'h2', 'img', 'p']);
    });

    test('reports text_colour as unsupported rather than silently ignoring it', () {
      expect(css.unsupported.single.message, contains('"text_colour"'));
      expect(css.unsupported.single.line, 5);
      expect(css.styleFor(const NewsBlock(tag: 'p')), isEmpty);
    });
  });

  group('palette', () {
    test('a class on its own drops a div with that class and placeholder text', () {
      final block = parseNewsCss('.callout { color: red; }').palette.single.toBlock();

      expect(block, const NewsBlock(tag: 'div', className: 'callout', text: 'text'));
    });

    test('a tag with a class keeps both', () {
      final block = parseNewsCss('p.note { color: red; }').palette.single.toBlock();

      expect(block, const NewsBlock(tag: 'p', className: 'note', text: 'text'));
    });

    test('an image chip drops an image with no text', () {
      final block = parseNewsCss('img { width: 100%; }').palette.single.toBlock();

      expect(block.isImage, isTrue);
      expect(block.text, isEmpty);
    });

    test('a selector list makes one chip each, and repeats appear once', () {
      expect(labels(parseNewsCss('h1, h2 { color: red; } h1 { margin: 0; }')), ['h1', 'h2']);
    });

    test('a rule with no declarations still gets a chip', () {
      expect(labels(parseNewsCss('blockquote {}')), ['blockquote']);
    });
  });

  group('unsupported selectors', () {
    for (final (source, reason) in [
      ('div p { color: red; }', 'nested'),
      ('div > p { color: red; }', 'nested'),
      ('a:hover { color: red; }', 'not supported'),
      ('#intro { color: red; }', 'not supported'),
      ('* { color: red; }', 'not supported'),
      ('p::before { color: red; }', 'not supported'),
      ('.a.b { color: red; }', 'not supported'),
      ('body { color: red; }', 'not a tag articles can use'),
      ('script { color: red; }', 'not a tag articles can use'),
    ]) {
      test('"$source" is skipped and explained', () {
        final css = parseNewsCss(source);

        expect(css.palette, isEmpty);
        expect(css.unsupported.single.message, contains(reason));
      });
    }

    test('an unsupported selector in a list does not take the others with it', () {
      final css = parseNewsCss('h1, a:hover { color: red; }');

      expect(labels(css), ['h1']);
      expect(css.unsupported, hasLength(1));
    });

    test('@media rules are reported', () {
      final css = parseNewsCss('@media (max-width: 600px) { p { color: red; } }');

      expect(css.unsupported.single.message, contains('@media'));
    });
  });

  group('unsupported properties and values', () {
    test('grid layout is flagged and dropped', () {
      final css = parseNewsCss('div { display: grid; color: red; }');

      expect(css.unsupported.single.message, contains('display: grid'));
      expect(css.styleFor(const NewsBlock(tag: 'div')), {'color': 'red'});
    });

    test('properties the renderer ignores are flagged', () {
      final css = parseNewsCss('p { opacity: 0.5; transform: rotate(3deg); }');

      expect([for (final p in css.unsupported) p.message], [
        contains('"opacity"'),
        contains('"transform"'),
      ]);
    });

    test('rem and viewport units are flagged', () {
      final css = parseNewsCss('h1 { font-size: 2rem; margin: 1vh 0; padding: 4px; }');

      expect(css.unsupported, hasLength(2));
      expect(css.unsupported.first.message, contains('"rem"'));
      expect(css.styleFor(const NewsBlock(tag: 'h1')), {'padding': '4px'});
    });

    test('margin, padding, border and text-decoration longhands are supported', () {
      for (final property in [
        'margin-top',
        'padding-left',
        'border-left',
        'border-top-left-radius',
        'text-decoration-color',
      ]) {
        expect(isSupportedProperty(property), isTrue, reason: property);
      }
      expect(isSupportedProperty('marginal'), isFalse);
    });
  });

  group('errors', () {
    test('a syntax error is reported with its line, and the good rules still apply', () {
      final css = parseNewsCss('h1 { color: red; }\np { color: ; \n');

      expect(css.hasErrors, isTrue);
      expect(css.errors.first.line, isNotNull);
      expect(css.styleFor(const NewsBlock(tag: 'h1')), {'color': 'red'});
    });

    test('an empty box parses to nothing without errors', () {
      final css = parseNewsCss('');

      expect(css.errors, isEmpty);
      expect(css.palette, isEmpty);
    });
  });

  group('styleFor', () {
    test('a block gets its tag rule and its class rule', () {
      final css = parseNewsCss('div { margin: 0; } .callout { padding: 8px; }');

      expect(
        css.styleFor(const NewsBlock(tag: 'div', className: 'callout')),
        {'margin': '0', 'padding': '8px'},
      );
    });

    test('a class beats a tag even when the tag rule comes later', () {
      final css = parseNewsCss('.note { color: blue; } p { color: red; }');

      expect(css.styleFor(const NewsBlock(tag: 'p', className: 'note'))['color'], 'blue');
      expect(css.styleFor(const NewsBlock(tag: 'p'))['color'], 'red');
    });

    test('a tag with a class beats a class alone', () {
      final css = parseNewsCss('p.note { color: green; } .note { color: blue; }');

      expect(css.styleFor(const NewsBlock(tag: 'p', className: 'note'))['color'], 'green');
      expect(css.styleFor(const NewsBlock(tag: 'div', className: 'note'))['color'], 'blue');
    });

    test('the later of two equal rules wins', () {
      final css = parseNewsCss('p { color: red; } p { color: blue; }');

      expect(css.styleFor(const NewsBlock(tag: 'p'))['color'], 'blue');
    });

    test('!important beats a more specific rule', () {
      final css = parseNewsCss('p { color: red !important; } p.note { color: blue; }');

      expect(css.styleFor(const NewsBlock(tag: 'p', className: 'note'))['color'], 'red');
    });

    test('values keep their spaces, commas and functions', () {
      final css = parseNewsCss(
        'p { font-family: "Georgia", serif; border-left: 4px solid rgb(45, 106, 79); }',
      );

      expect(css.styleFor(const NewsBlock(tag: 'p')), {
        'font-family': '"Georgia", serif',
        'border-left': '4px solid rgb(45, 106, 79)',
      });
    });

    test('a block whose selector was removed is left unstyled', () {
      final css = parseNewsCss('h1 { color: red; }');

      expect(css.styleFor(const NewsBlock(tag: 'div', className: 'gone')), isEmpty);
    });
  });

  group('articleToHtml', () {
    final css = parseNewsCss(kDefaultNewsCss);

    test('puts each block\'s styles inline, with its class', () {
      final html = blockToHtml(css, const NewsBlock(tag: 'div', className: 'callout', text: 'text'));

      expect(html, startsWith('<div class="callout" style="background-color: #e9f5ee; '));
      expect(html, endsWith('>text</div>'));
    });

    test('escapes text so it can never become markup', () {
      final html = blockToHtml(
        parseNewsCss(''),
        const NewsBlock(tag: 'p', text: '<script>alert("hi")</script> & more'),
      );

      expect(html, '<p>&lt;script&gt;alert(&quot;hi&quot;)&lt;/script&gt; &amp; more</p>');
    });

    test('escapes quotes in style values', () {
      final html = blockToHtml(
        parseNewsCss('p { font-family: "Georgia"; }'),
        const NewsBlock(tag: 'p', text: 'x'),
      );

      expect(html, '<p style="font-family: &quot;Georgia&quot;">x</p>');
    });

    test('turns line breaks into <br>', () {
      expect(
        blockToHtml(parseNewsCss(''), const NewsBlock(tag: 'p', text: 'one\ntwo')),
        '<p>one<br>two</p>',
      );
    });

    test('images carry their source, or a placeholder description without one', () {
      expect(
        blockToHtml(parseNewsCss(''), const NewsBlock(tag: 'img', src: 'https://e.com/a.png')),
        '<img src="https://e.com/a.png" alt="Image">',
      );
      expect(
        blockToHtml(parseNewsCss(''), const NewsBlock(tag: 'img')),
        '<img alt="Image placeholder">',
      );
    });

    test('a tag outside the allowed set renders as a div', () {
      expect(
        blockToHtml(parseNewsCss(''), const NewsBlock(tag: 'script', text: 'x')),
        '<div>x</div>',
      );
    });

    test('joins blocks in order', () {
      final html = articleToHtml(parseNewsCss(''), const [
        NewsBlock(tag: 'h1', text: 'Title'),
        NewsBlock(tag: 'p', text: 'Body'),
      ]);

      expect(html, '<h1>Title</h1>\n<p>Body</p>');
    });
  });
}
