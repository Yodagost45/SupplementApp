import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// Puts [separator] between the pieces of text in [child] when they are
/// copied together.
///
/// Flutter joins the text of separate widgets with nothing between them, so
/// a heading and the paragraph under it would paste as one run-on line.
///
/// Only does anything inside a [SelectionArea]. Can be nested: an inner one
/// counts as a single piece of the outer one. A scroll view also counts as a
/// single piece, so text inside one needs its own.
class CopySeparated extends StatefulWidget {
  const CopySeparated({super.key, this.separator = '\n', required this.child});

  final String separator;
  final Widget child;

  @override
  State<CopySeparated> createState() => _CopySeparatedState();
}

class _CopySeparatedState extends State<CopySeparated> {
  late final _delegate = _SeparatingDelegate(widget.separator);

  @override
  void didUpdateWidget(CopySeparated oldWidget) {
    super.didUpdateWidget(oldWidget);
    _delegate.separator = widget.separator;
  }

  @override
  void dispose() {
    _delegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      SelectionContainer(delegate: _delegate, child: widget.child);
}

class _SeparatingDelegate extends StaticSelectionContainerDelegate {
  _SeparatingDelegate(this.separator);

  String separator;

  @override
  SelectedContent? getSelectedContent() {
    final pieces = [
      for (final selectable in selectables) ?selectable.getSelectedContent()?.plainText,
    ].where((text) => text.isNotEmpty);
    return pieces.isEmpty ? null : SelectedContent(plainText: pieces.join(separator));
  }
}
