import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:rag_contracts/rag_contracts.dart';

import 'article_html.dart';
import 'news_css.dart';

/// The base text style of an article: black on white, whatever the app's
/// theme, since articles are written for a white page.
const kArticleTextStyle = TextStyle(color: Colors.black, fontSize: 16);

/// One block of an article, styled by [css].
///
/// Shared by the editor's preview and the reader's article page, so what
/// the admin sees is what readers get.
class ArticleBlockView extends StatelessWidget {
  const ArticleBlockView({super.key, required this.css, required this.block});

  final ParsedNewsCss css;
  final NewsBlock block;

  @override
  Widget build(BuildContext context) {
    if (block.isImage && block.src == null) return const ImagePlaceholder();
    return HtmlWidget(blockToHtml(css, block), textStyle: kArticleTextStyle);
  }
}

/// A block's top and bottom margins in logical pixels.
///
/// The renderer drops vertical margins at the edges of what it draws, and
/// each block is drawn on its own, so the article lays them out itself.
/// Understands `px` and `em`; anything else counts as zero.
({double top, double bottom}) verticalMargins(ParsedNewsCss css, NewsBlock block) {
  final style = css.styleFor(block);
  final fontSize = _length(style['font-size'], kArticleTextStyle.fontSize!) ?? kArticleTextStyle.fontSize!;

  var top = 0.0;
  var bottom = 0.0;
  for (final MapEntry(:key, :value) in style.entries) {
    if (key == 'margin') {
      final parts = value.split(RegExp(r'\s+'));
      top = _length(parts[0], fontSize) ?? 0;
      bottom = _length(parts.length > 2 ? parts[2] : parts[0], fontSize) ?? 0;
    } else if (key == 'margin-top') {
      top = _length(value, fontSize) ?? 0;
    } else if (key == 'margin-bottom') {
      bottom = _length(value, fontSize) ?? 0;
    }
  }
  return (top: top, bottom: bottom);
}

/// The gap above each block and below the last, with adjacent margins
/// collapsing to the larger, as in a browser. One more entry than [blocks].
List<double> blockGaps(ParsedNewsCss css, List<NewsBlock> blocks) {
  final margins = [for (final block in blocks) verticalMargins(css, block)];
  return [
    for (var i = 0; i <= blocks.length; i++)
      if (i == 0)
        blocks.isEmpty ? 0 : margins.first.top
      else if (i == blocks.length)
        margins.last.bottom
      else
        margins[i - 1].bottom > margins[i].top ? margins[i - 1].bottom : margins[i].top,
  ];
}

double? _length(String? value, double em) {
  final match = RegExp(r'^(-?[\d.]+)(px|em)?$').firstMatch(value?.trim() ?? '');
  if (match == null) return null;
  final number = double.tryParse(match[1]!);
  if (number == null) return null;
  return match[2] == 'em' ? number * em : number;
}

/// Stands in for an image block that has no URL yet.
class ImagePlaceholder extends StatelessWidget {
  const ImagePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => Container(
        height: 160,
        margin: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: Colors.grey.shade200,
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.image_outlined, size: 40, color: Colors.black45),
              SizedBox(height: 4),
              Text('Image', style: TextStyle(color: Colors.black54)),
            ],
          ),
        ),
      );
}

/// The white page an article sits on: the `action_frame`.
class ActionFrameBox extends StatelessWidget {
  const ActionFrameBox({super.key, required this.child, this.framed = true});

  final Widget child;

  /// A bordered card in the editor; a plain white page for readers.
  final bool framed;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('action_frame'),
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 160),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          border: framed ? Border.all(color: Theme.of(context).colorScheme.outlineVariant) : null,
          borderRadius: framed ? BorderRadius.circular(8) : null,
        ),
        child: DefaultTextStyle.merge(style: kArticleTextStyle, child: child),
      );
}

/// A whole article, read-only, as readers see it.
class ArticleView extends StatelessWidget {
  const ArticleView({super.key, required this.css, required this.blocks, this.framed = true});

  final ParsedNewsCss css;
  final List<NewsBlock> blocks;
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final gaps = blockGaps(css, blocks);
    return ActionFrameBox(
      framed: framed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < blocks.length; i++) ...[
            SizedBox(height: gaps[i]),
            ArticleBlockView(css: css, block: blocks[i]),
          ],
          if (blocks.isNotEmpty) SizedBox(height: gaps.last),
        ],
      ),
    );
  }
}
