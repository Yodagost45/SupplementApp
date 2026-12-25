import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A [SelectionArea] whose text can also be copied in a phone's browser.
///
/// On the web Flutter leaves the Copy button to the browser's own menu, but
/// phone browsers don't offer one for text Flutter has drawn. So while one of
/// these is on screen in a phone's browser, Flutter's own menu is used. With
/// a mouse, the browser's right-click menu works and is left alone.
class CopyableArea extends StatefulWidget {
  const CopyableArea({super.key, required this.child});

  final Widget child;

  @override
  State<CopyableArea> createState() => _CopyableAreaState();
}

class _CopyableAreaState extends State<CopyableArea> {
  /// The setting is app-wide, so it is only put back when the last one goes.
  static var _mounted = 0;

  final _usesFlutterMenu = kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    if (_usesFlutterMenu && _mounted++ == 0) BrowserContextMenu.disableContextMenu();
  }

  @override
  void dispose() {
    if (_usesFlutterMenu && --_mounted == 0) BrowserContextMenu.enableContextMenu();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
        contextMenuBuilder: (context, region) => AdaptiveTextSelectionToolbar.buttonItems(
          anchors: region.contextMenuAnchors,
          buttonItems: [
            for (final item in region.contextMenuButtonItems)
              // Flutter offers Share on Android, but it does nothing on the web.
              if (!kIsWeb || item.type != ContextMenuButtonType.share) item,
          ],
        ),
        child: widget.child,
      );
}
