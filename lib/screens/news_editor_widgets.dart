import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:rag_contracts/rag_contracts.dart';

import '../news/article_html.dart';
import '../news/article_view.dart';
import '../news/news_css.dart';

/// What can be dropped on the article: a new block from the palette, or an
/// existing block being moved.
sealed class ArticleDrag {
  const ArticleDrag();
}

class NewBlockDrag extends ArticleDrag {
  const NewBlockDrag(this.selector);
  final NewsSelector selector;
}

class MoveBlockDrag extends ArticleDrag {
  const MoveBlockDrag(this.index);
  final int index;
}

/// One chip per selector in the CSS, each drawn in its own style, to drag
/// onto the article.
class SelectorPalette extends StatelessWidget {
  const SelectorPalette({super.key, required this.css, this.vertical = false});

  final ParsedNewsCss css;

  /// A column beside the preview on wide screens; a wrapping row above it on
  /// narrow ones.
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final palette = css.palette;
    final heading = Text('Drag onto the article', style: Theme.of(context).textTheme.titleSmall);
    if (palette.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: 8),
          const Text('Add a rule to the CSS, such as h1 { } or .callout { }, to get a tag here.'),
        ],
      );
    }

    final chips = [
      for (final selector in palette) _PaletteChip(css: css, selector: selector),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        const SizedBox(height: 8),
        if (vertical)
          for (final chip in chips) Padding(padding: const EdgeInsets.only(bottom: 8), child: chip)
        else
          Wrap(spacing: 8, runSpacing: 8, children: chips),
      ],
    );
  }
}

class _PaletteChip extends StatelessWidget {
  const _PaletteChip({required this.css, required this.selector});

  final ParsedNewsCss css;
  final NewsSelector selector;

  @override
  Widget build(BuildContext context) {
    final chip = _ChipFace(css: css, selector: selector);
    return Draggable<ArticleDrag>(
      key: ValueKey('chip-${selector.label}'),
      data: NewBlockDrag(selector),
      // The pointer, not the chip's corner, decides where the block lands.
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        color: Colors.transparent,
        child: Opacity(opacity: 0.85, child: chip),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: chip),
      child: MouseRegion(cursor: SystemMouseCursors.grab, child: chip),
    );
  }
}

/// The chip itself: the selector's name, and a sample in its style.
class _ChipFace extends StatelessWidget {
  const _ChipFace({required this.css, required this.selector});

  final ParsedNewsCss css;
  final NewsSelector selector;

  @override
  Widget build(BuildContext context) {
    final block = selector.toBlock();
    return Container(
      width: 180,
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Theme.of(context).colorScheme.outline),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            selector.label,
            style: const TextStyle(
              fontFamily: 'RobotoMono',
              fontFamilyFallback: ['monospace'],
              fontSize: 12,
              color: Colors.black54,
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: 36,
            child: Align(
              alignment: Alignment.centerLeft,
              child: block.isImage
                  ? const Icon(Icons.image_outlined, color: Colors.black45)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      // A sample only: the block's own margins would just
                      // shrink it, so they are left out here.
                      child: IgnorePointer(
                        child: HtmlWidget(
                          blockToHtml(css, block).replaceAll(_margins, ''),
                          textStyle: kArticleTextStyle,
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

final _margins = RegExp(r'margin[a-z-]*: [^;"]*;? ?');

/// The article in the editor: every block a drop target, a line showing
/// where a drop will land, long-press to move a block, tap to edit it.
class EditableArticle extends StatefulWidget {
  const EditableArticle({
    super.key,
    required this.css,
    required this.blocks,
    required this.onInsert,
    required this.onMove,
    required this.onTapBlock,
  });

  final ParsedNewsCss css;
  final List<NewsBlock> blocks;

  /// A palette chip was dropped; [index] is where the new block goes.
  final void Function(int index, NewsSelector selector) onInsert;

  /// The block at [from] was dragged to the gap before [to] (`blocks.length`
  /// for the end).
  final void Function(int from, int to) onMove;
  final void Function(int index) onTapBlock;

  @override
  State<EditableArticle> createState() => _EditableArticleState();
}

class _EditableArticleState extends State<EditableArticle> {
  /// The gap the current drag would drop into, 0 to `blocks.length`. Null
  /// when nothing is being dragged over the article.
  int? _gap;

  void _drop(ArticleDrag drag, int gap) {
    setState(() => _gap = null);
    switch (drag) {
      case NewBlockDrag(:final selector):
        widget.onInsert(gap, selector);
      case MoveBlockDrag(:final index):
        // Dropping a block just above or below itself changes nothing.
        if (gap != index && gap != index + 1) widget.onMove(index, gap);
    }
  }

  void _hover(int gap) {
    if (_gap != gap) setState(() => _gap = gap);
  }

  void _leave() {
    if (_gap != null) setState(() => _gap = null);
  }

  bool _styled(NewsBlock block) =>
      widget.css.rules.any((rule) => rule.selector.matches(block));

  @override
  Widget build(BuildContext context) {
    final blocks = widget.blocks;
    final gaps = blockGaps(widget.css, blocks);
    // Anywhere on the page that is not a block (the padding, the empty space
    // under a short article) adds to the end. Blocks are nearer the pointer
    // in the hit test, so they still get drops on themselves.
    return DragTarget<ArticleDrag>(
      key: const Key('article_page'),
      onMove: (_) => _hover(blocks.length),
      onLeave: (_) => _leave(),
      onAcceptWithDetails: (details) => _drop(details.data, blocks.length),
      builder: (context, _, _) => _page(blocks, gaps),
    );
  }

  Widget _page(List<NewsBlock> blocks, List<double> gaps) {
    return ActionFrameBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < blocks.length; i++) ...[
            _DropLine(visible: _gap == i),
            _BlockTarget(
              key: ValueKey('block-$i'),
              index: i,
              onHover: _hover,
              onLeave: _leave,
              onDrop: _drop,
              child: _EditableBlock(
                gap: gaps[i],
                index: i,
                css: widget.css,
                block: blocks[i],
                styled: _styled(blocks[i]),
                onTap: () => widget.onTapBlock(i),
              ),
            ),
          ],
          _DropLine(visible: _gap == blocks.length),
          if (blocks.isNotEmpty) SizedBox(height: gaps.last),
          _EndTarget(
            empty: blocks.isEmpty,
            onHover: () => _hover(blocks.length),
            onLeave: _leave,
            onDrop: (drag) => _drop(drag, blocks.length),
          ),
        ],
      ),
    );
  }
}

/// Accepts a drop on one block: the top half drops above it, the bottom half
/// below.
class _BlockTarget extends StatelessWidget {
  const _BlockTarget({
    super.key,
    required this.index,
    required this.onHover,
    required this.onLeave,
    required this.onDrop,
    required this.child,
  });

  final int index;
  final void Function(int gap) onHover;
  final VoidCallback onLeave;
  final void Function(ArticleDrag drag, int gap) onDrop;
  final Widget child;

  int _gapAt(BuildContext context, Offset global) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return index;
    final local = box.globalToLocal(global);
    return local.dy < box.size.height / 2 ? index : index + 1;
  }

  @override
  Widget build(BuildContext context) => DragTarget<ArticleDrag>(
        onMove: (details) => onHover(_gapAt(context, details.offset)),
        onLeave: (_) => onLeave(),
        onAcceptWithDetails: (details) => onDrop(details.data, _gapAt(context, details.offset)),
        builder: (context, _, _) => child,
      );
}

/// The space under the last block, so a drop can always go at the end. When
/// the article is empty it fills the page and says what to do.
class _EndTarget extends StatelessWidget {
  const _EndTarget({
    required this.empty,
    required this.onHover,
    required this.onLeave,
    required this.onDrop,
  });

  final bool empty;
  final VoidCallback onHover;
  final VoidCallback onLeave;
  final void Function(ArticleDrag drag) onDrop;

  @override
  Widget build(BuildContext context) => DragTarget<ArticleDrag>(
        key: const Key('article_end'),
        onMove: (_) => onHover(),
        onLeave: (_) => onLeave(),
        onAcceptWithDetails: (details) => onDrop(details.data),
        builder: (context, candidates, _) => Container(
          height: empty ? 128 : 48,
          alignment: Alignment.center,
          child: empty
              ? Text(
                  candidates.isEmpty ? 'Drag a tag here to start the article.' : 'Drop to add it.',
                  style: const TextStyle(color: Colors.black54),
                )
              : null,
        ),
      );
}

/// Shows where a dragged block will land.
class _DropLine extends StatelessWidget {
  const _DropLine({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        height: visible ? 4 : 0,
        margin: EdgeInsets.symmetric(vertical: visible ? 2 : 0),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

/// A block in the editor: tap to edit, long-press and drag to move.
class _EditableBlock extends StatelessWidget {
  const _EditableBlock({
    required this.gap,
    required this.index,
    required this.css,
    required this.block,
    required this.styled,
    required this.onTap,
  });

  /// The block's top margin, collapsed with the one above. Part of the
  /// block, so a drop or tap there counts as on it.
  final double gap;
  final int index;
  final ParsedNewsCss css;
  final NewsBlock block;

  /// False when no rule in the CSS matches it any more.
  final bool styled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final view = ArticleBlockView(css: css, block: block);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: gap),
        if (!styled)
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.only(bottom: 2),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.amber.shade100,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'No CSS for ${_label(block)}',
                style: const TextStyle(fontSize: 11, color: Colors.black87),
              ),
            ),
          ),
        view,
      ],
    );

    return LongPressDraggable<ArticleDrag>(
      data: MoveBlockDrag(index),
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        elevation: 4,
        color: Colors.white,
        child: SizedBox(width: 280, child: Padding(padding: const EdgeInsets.all(8), child: view)),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: content),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: content,
        ),
      ),
    );
  }
}

String _label(NewsBlock block) =>
    '${block.tag}${block.className == null ? '' : '.${block.className}'}';
