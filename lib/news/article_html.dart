import 'package:rag_contracts/rag_contracts.dart';

import 'news_css.dart';

/// Builds the HTML the renderer draws for an article: one element per block,
/// each carrying the CSS that applies to it as an inline `style`.
///
/// Inline styles rather than a `<style>` sheet because the renderer
/// (`flutter_widget_from_html_core`) reads only inline ones. That also keeps
/// the CSS inside the article: nothing else in the app is touched.
///
/// Every piece of text is escaped, so whatever an admin types shows as text
/// and is never parsed as markup.
String articleToHtml(ParsedNewsCss css, List<NewsBlock> blocks) =>
    [for (final block in blocks) blockToHtml(css, block)].join('\n');

/// One block's element. See [articleToHtml].
String blockToHtml(ParsedNewsCss css, NewsBlock block) {
  final style = css.styleFor(block);
  final attributes = [
    if (block.className case final className?) 'class="${_escape(className)}"',
    if (style.isNotEmpty)
      'style="${_escape([for (final e in style.entries) '${e.key}: ${e.value}'].join('; '))}"',
  ];

  if (block.isImage) {
    return '<img${_attrs([
      if (block.src case final src?) 'src="${_escape(src)}"',
      'alt="${block.src == null ? 'Image placeholder' : 'Image'}"',
      ...attributes,
    ])}>';
  }

  // Tags come from the contracts' allowed set, so this never builds a
  // <script>; the check holds for a block that skipped validation.
  final tag = kNewsBlockTags.contains(block.tag) ? block.tag : 'div';
  final text = _escape(block.text).replaceAll('\n', '<br>');
  return '<$tag${_attrs(attributes)}>$text</$tag>';
}

String _attrs(List<String> attributes) =>
    attributes.isEmpty ? '' : ' ${attributes.join(' ')}';

String _escape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
