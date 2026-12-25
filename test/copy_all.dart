import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Clicks on [text], presses Ctrl+A then Ctrl+C, and returns what was copied.
Future<String?> copyAll(WidgetTester tester, Finder text) async {
  String? copied;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = (call.arguments as Map<Object?, Object?>)['text'] as String?;
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  await tester.tap(text.first, kind: PointerDeviceKind.mouse);
  await tester.pumpAndSettle();
  for (final key in [LogicalKeyboardKey.keyA, LogicalKeyboardKey.keyC]) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }
  return copied;
}
