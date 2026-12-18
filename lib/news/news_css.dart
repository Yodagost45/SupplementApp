import 'package:csslib/parser.dart' as css;
import 'package:csslib/visitor.dart' as css;
import 'package:rag_contracts/rag_contracts.dart';

import 'default_css.dart';

/// The selectors the editor understands: a tag (`h1`), a class (`.callout`),
/// or both (`p.note`). Each one becomes a palette chip.
class NewsSelector {
  const NewsSelector({this.tag, this.className})
      : assert(tag != null || className != null);

  /// Lower case. Null for a class on its own.
  final String? tag;
  final String? className;

  /// As it would be written in CSS: `h1`, `.callout`, `p.note`.
  String get label => '${tag ?? ''}${className == null ? '' : '.$className'}';

  /// Higher wins when two rules set the same property: a class beats a tag,
  /// and a tag with a class beats either.
  int get specificity => (tag == null ? 0 : 1) + (className == null ? 0 : 10);

  /// The block a palette chip drops onto the article. A class on its own
  /// becomes a `div`, and an image has no text.
  NewsBlock toBlock() {
    final tag = this.tag ?? 'div';
    return NewsBlock(
      tag: tag,
      className: className,
      text: tag == 'img' ? '' : kPlaceholderText,
    );
  }

  bool matches(NewsBlock block) =>
      (tag == null || tag == block.tag) &&
      (className == null || className == block.className);

  @override
  bool operator ==(Object other) =>
      other is NewsSelector && other.tag == tag && other.className == className;

  @override
  int get hashCode => Object.hash(tag, className);

  @override
  String toString() => 'NewsSelector($label)';
}

/// One `property: value` pair, in the order written.
class CssDeclaration {
  const CssDeclaration(this.property, this.value, {this.important = false});

  /// Lower case.
  final String property;
  final String value;
  final bool important;

  @override
  bool operator ==(Object other) =>
      other is CssDeclaration &&
      other.property == property &&
      other.value == value &&
      other.important == important;

  @override
  int get hashCode => Object.hash(property, value, important);

  @override
  String toString() => '$property: $value${important ? ' !important' : ''}';
}

/// A rule the editor can apply: one selector and its declarations.
///
/// `h1, h2 { … }` becomes two rules that share [declarations].
class NewsCssRule {
  const NewsCssRule(this.selector, this.declarations, this.order);

  final NewsSelector selector;
  final List<CssDeclaration> declarations;

  /// Position in the stylesheet, so a later rule beats an earlier one of the
  /// same specificity.
  final int order;
}

/// Something in the CSS the admin should know about. [line] counts from 1;
/// null when it cannot be placed.
class CssProblem {
  const CssProblem(this.message, {this.line});

  final String message;
  final int? line;

  @override
  String toString() => line == null ? message : 'Line $line: $message';
}

/// The CSS box, parsed.
class ParsedNewsCss {
  const ParsedNewsCss({
    required this.rules,
    required this.errors,
    required this.unsupported,
  });

  final List<NewsCssRule> rules;

  /// Syntax errors. The rules that did parse still apply, so the editor can
  /// keep its last good styles while the admin is mid-edit.
  final List<CssProblem> errors;

  /// Selectors, properties and units the renderer ignores.
  final List<CssProblem> unsupported;

  bool get hasErrors => errors.isNotEmpty;

  /// One chip per selector, in the order they first appear.
  List<NewsSelector> get palette {
    final seen = <NewsSelector>{};
    return [
      for (final rule in rules)
        if (seen.add(rule.selector)) rule.selector,
    ];
  }

  /// The declarations that apply to [block], in cascade order with repeats
  /// resolved: the last value of each property wins.
  ///
  /// Rules apply from least to most specific, then in source order, and an
  /// `!important` declaration beats any that is not.
  Map<String, String> styleFor(NewsBlock block) {
    final matching = [
      for (final rule in rules)
        if (rule.selector.matches(block)) rule,
    ]..sort((a, b) {
        final bySpecificity = a.selector.specificity.compareTo(b.selector.specificity);
        return bySpecificity != 0 ? bySpecificity : a.order.compareTo(b.order);
      });

    final style = <String, String>{};
    final important = <String>{};
    for (final rule in matching) {
      for (final declaration in rule.declarations) {
        if (important.contains(declaration.property) && !declaration.important) continue;
        if (declaration.important) important.add(declaration.property);
        // Remove first so the property moves to where it was last set.
        style.remove(declaration.property);
        style[declaration.property] = declaration.value;
      }
    }
    return style;
  }
}

/// Parses the CSS box into rules the renderer can apply.
///
/// Never throws: whatever cannot be used is reported in [ParsedNewsCss.errors]
/// or [ParsedNewsCss.unsupported] instead.
ParsedNewsCss parseNewsCss(String source) {
  final messages = <css.Message>[];
  final sheet = css.parse(_dropStraySemicolons(source), errors: messages);

  final errors = [
    for (final message in messages)
      CssProblem(message.message, line: _line(message.span?.start.line)),
  ];

  final rules = <NewsCssRule>[];
  final unsupported = <CssProblem>[];
  var order = 0;

  for (final node in sheet.topLevels) {
    if (node is! css.RuleSet) {
      unsupported.add(CssProblem(
        switch (_firstWord(node.span?.text)) {
          '' => 'At-rules are not supported.',
          final word => '@$word rules are not supported.',
        },
        line: _line(node.span?.start.line),
      ));
      continue;
    }

    final declarations = _declarations(node.declarationGroup, unsupported);
    for (final selector in node.selectorGroup?.selectors ?? const <css.Selector>[]) {
      final parsed = _selector(selector);
      final line = _line(selector.span?.start.line);
      switch (parsed) {
        case _Usable(:final selector):
          rules.add(NewsCssRule(selector, declarations, order++));
        case _Unusable(:final reason):
          unsupported.add(CssProblem(reason, line: line));
      }
    }
  }

  return ParsedNewsCss(rules: rules, errors: errors, unsupported: unsupported);
}

sealed class _SelectorResult {}

class _Usable extends _SelectorResult {
  _Usable(this.selector);
  final NewsSelector selector;
}

class _Unusable extends _SelectorResult {
  _Unusable(this.reason);
  final String reason;
}

_SelectorResult _selector(css.Selector selector) {
  final text = selector.span?.text.trim() ?? '$selector';
  final parts = selector.simpleSelectorSequences;

  String? tag;
  String? className;
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (i > 0 && !part.isCombinatorNone) {
      return _Unusable('"$text" targets nested elements, which articles do not have. '
          'Use a single tag or class.');
    }
    switch (part.simpleSelector) {
      case css.ClassSelector(:final name) when className == null:
        className = name;
      case css.ElementSelector(:final name) when tag == null && i == 0 && name != '*':
        tag = name.toLowerCase();
      default:
        return _Unusable('"$text" is not supported. Use a tag (h1), a class (.callout), '
            'or both (p.note).');
    }
  }

  if (tag != null && !kNewsBlockTags.contains(tag)) {
    return _Unusable('"$tag" is not a tag articles can use. '
        'Use one of: ${kNewsBlockTags.join(', ')}.');
  }
  if (tag == null && className == null) {
    return _Unusable('"$text" is not supported.');
  }
  return _Usable(NewsSelector(tag: tag, className: className));
}

List<CssDeclaration> _declarations(css.DeclarationGroup group, List<CssProblem> unsupported) {
  final declarations = <CssDeclaration>[];
  for (final node in group.declarations) {
    if (node is! css.Declaration) continue;
    final property = node.property.toLowerCase();
    final value = _value(node.span.text);
    if (value.isEmpty) continue;

    final line = _line(node.span.start.line);
    if (!isSupportedProperty(property)) {
      unsupported.add(CssProblem(
        '"$property" is not supported, so it will not show in the article.',
        line: line,
      ));
      continue;
    }
    if (property == 'display' && !_supportedDisplays.contains(value.toLowerCase())) {
      unsupported.add(CssProblem(
        '"display: $value" is not supported. Use block, inline, inline-block, flex or none.',
        line: line,
      ));
      continue;
    }
    final unit = _unsupportedUnit.firstMatch(value);
    if (unit != null) {
      unsupported.add(CssProblem(
        '"${unit.group(1)}" units are not supported in "$property". Use em, px or %.',
        line: line,
      ));
      continue;
    }
    declarations.add(CssDeclaration(property, value, important: node.important));
  }
  return declarations;
}

/// The value as the admin wrote it, without `!important`.
String _value(String declarationText) {
  final colon = declarationText.indexOf(':');
  if (colon < 0) return '';
  return declarationText
      .substring(colon + 1)
      .replaceFirst(RegExp(r'!\s*important\s*$', caseSensitive: false), '')
      .trim();
}

/// Units the renderer has no idea about. It reads em, px, pt and %.
final _unsupportedUnit =
    RegExp(r'\d(rem|vh|vw|vmin|vmax|ch|ex|cm|mm|in|pc)\b', caseSensitive: false);

const _supportedDisplays = {'block', 'inline', 'inline-block', 'flex', 'none'};

/// Properties `flutter_widget_from_html_core` applies from an inline style.
const _supportedProperties = {
  'color',
  'background',
  'background-color',
  'background-image',
  'background-position',
  'background-repeat',
  'background-size',
  'box-shadow',
  'direction',
  'display',
  'font-family',
  'font-size',
  'font-style',
  'font-weight',
  'height',
  'line-height',
  'max-height',
  'max-lines',
  'max-width',
  'min-height',
  'min-width',
  'text-align',
  'text-overflow',
  'vertical-align',
  'white-space',
  'width',
};

/// Families where every longhand (`margin-top`, `border-left-color` …) is
/// supported too.
const _supportedPrefixes = ['margin', 'padding', 'border', 'text-decoration'];

bool isSupportedProperty(String property) =>
    _supportedProperties.contains(property) ||
    _supportedPrefixes.any((prefix) => property == prefix || property.startsWith('$prefix-'));

int? _line(int? zeroBased) => zeroBased == null ? null : zeroBased + 1;

String _firstWord(String? text) {
  return text?.trim().replaceFirst('@', '').split(RegExp(r'[\s{(]')).first ?? '';
}

/// `h1 {};` is a common slip, and the parser gives up on every rule after
/// it. Blanking the `;` (to a space, so line numbers stay right) lets the
/// rest of the sheet through.
String _dropStraySemicolons(String source) =>
    source.replaceAllMapped(RegExp(r'\}(\s*);'), (m) => '}${m[1]} ');
