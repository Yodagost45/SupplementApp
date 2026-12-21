/// Tags an article block may use.
///
/// Kept small on purpose: every one is a plain text container the app's HTML
/// renderer draws, except `img`, which draws its [NewsBlock.src].
const kNewsBlockTags = {
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'p',
  'div',
  'span',
  'blockquote',
  'img',
};

/// Limits on one article, so a stray save cannot produce a document the
/// editor struggles to load. Firestore's own cap is 1 MiB per document.
const kMaxNewsTitleLength = 200;
const kMaxNewsCssLength = 20000;
const kMaxNewsBlocks = 200;
const kMaxNewsBlockTextLength = 5000;

/// A CSS class name the palette can produce: starts with a letter or `_`,
/// then letters, digits, `-` and `_`. No spaces, so one block has one class.
final _classNamePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*$');

/// One element of an article's body: `<tag class="className">text</tag>`,
/// or `<img src="src">` for an image.
///
/// The body is stored as blocks rather than raw HTML so it can never carry
/// scripts or attributes the renderer does not expect; HTML is built from the
/// blocks only when the article is shown.
class NewsBlock {
  const NewsBlock({
    required this.tag,
    this.className,
    this.text = '',
    this.src,
  });

  final String tag;

  /// Null for a block styled by its tag alone.
  final String? className;

  /// Ignored for `img`.
  final String text;

  /// `img` only. Null shows a placeholder image.
  final String? src;

  bool get isImage => tag == 'img';

  /// What is wrong with this block, in words an admin can act on. Empty when
  /// it is ready to save.
  List<String> problems() => [
        if (!kNewsBlockTags.contains(tag)) '"$tag" is not a tag articles can use.',
        if (className != null && !_classNamePattern.hasMatch(className!))
          '"$className" is not a valid class name.',
        if (text.length > kMaxNewsBlockTextLength)
          'The text is longer than $kMaxNewsBlockTextLength characters.',
        if (src != null && !isImage) 'Only an image can have a source URL.',
        if (src != null && isImage && !_isHttpsUrl(src!))
          'The image URL must start with https://.',
      ];

  factory NewsBlock.fromJson(Map<String, dynamic> json) => NewsBlock(
        tag: json['tag'] as String? ?? '',
        className: _nonEmpty(json['className']),
        text: json['text'] as String? ?? '',
        src: _nonEmpty(json['src']),
      );

  Map<String, dynamic> toJson() => {
        'tag': tag,
        'className': ?className,
        if (!isImage) 'text': text,
        'src': ?src,
      };

  @override
  bool operator ==(Object other) =>
      other is NewsBlock &&
      other.tag == tag &&
      other.className == className &&
      other.text == text &&
      other.src == src;

  @override
  int get hashCode => Object.hash(tag, className, text, src);

  @override
  String toString() => 'NewsBlock($tag${className == null ? '' : '.$className'})';
}

/// The body of `POST /news` and `PUT /news/<id>`: everything an admin edits.
class NewsArticleDraft {
  const NewsArticleDraft({
    required this.title,
    this.css = '',
    this.blocks = const [],
    this.published = false,
  });

  final String title;

  /// Exactly what the admin typed in the CSS box.
  final String css;
  final List<NewsBlock> blocks;

  /// Readers only ever see published articles.
  final bool published;

  /// Every problem with the article, each block's prefixed with its position.
  /// Empty when it is ready to save.
  List<String> problems() => [
        if (title.trim().isEmpty) 'The article needs a title.',
        if (title.trim().length > kMaxNewsTitleLength)
          'The title is longer than $kMaxNewsTitleLength characters.',
        if (css.length > kMaxNewsCssLength)
          'The CSS is longer than $kMaxNewsCssLength characters.',
        if (blocks.length > kMaxNewsBlocks)
          'An article can have at most $kMaxNewsBlocks blocks.',
        for (var i = 0; i < blocks.length; i++)
          for (final problem in blocks[i].problems()) 'Block ${i + 1}: $problem',
      ];

  factory NewsArticleDraft.fromJson(Map<String, dynamic> json) => NewsArticleDraft(
        title: json['title'] as String? ?? '',
        css: json['css'] as String? ?? '',
        blocks: _blocks(json['blocks']),
        published: json['published'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'title': title.trim(),
        'css': css,
        'blocks': [for (final b in blocks) b.toJson()],
        'published': published,
      };
}

/// A saved article: the response of `GET`, `POST` and `PUT` on `/news`.
class NewsArticle {
  const NewsArticle({
    required this.id,
    required this.title,
    this.css = '',
    this.blocks = const [],
    this.published = false,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String title;
  final String css;
  final List<NewsBlock> blocks;
  final bool published;

  /// Null only for documents written by hand without them.
  final DateTime? createdAt;
  final DateTime? updatedAt;

  NewsArticleDraft toDraft() =>
      NewsArticleDraft(title: title, css: css, blocks: blocks, published: published);

  factory NewsArticle.fromJson(Map<String, dynamic> json) => NewsArticle(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        css: json['css'] as String? ?? '',
        blocks: _blocks(json['blocks']),
        published: json['published'] as bool? ?? false,
        createdAt: _date(json['createdAt']),
        updatedAt: _date(json['updatedAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'css': css,
        'blocks': [for (final b in blocks) b.toJson()],
        'published': published,
        if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };
}

/// One row of `GET /news`: enough for the admin list, without the body.
class NewsArticleSummary {
  const NewsArticleSummary({
    required this.id,
    required this.title,
    required this.published,
    this.updatedAt,
  });

  final String id;
  final String title;
  final bool published;
  final DateTime? updatedAt;

  factory NewsArticleSummary.fromJson(Map<String, dynamic> json) => NewsArticleSummary(
        id: json['id'] as String,
        title: json['title'] as String? ?? '',
        published: json['published'] as bool? ?? false,
        updatedAt: _date(json['updatedAt']),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'published': published,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };
}

/// Response body of `GET /news`.
class NewsListResponse {
  const NewsListResponse({required this.articles});

  /// Most recently edited first.
  final List<NewsArticleSummary> articles;

  factory NewsListResponse.fromJson(Map<String, dynamic> json) => NewsListResponse(
        articles: (json['articles'] as List<dynamic>? ?? const [])
            .map((e) => NewsArticleSummary.fromJson(e as Map<String, dynamic>))
            .toList(growable: false),
      );

  Map<String, dynamic> toJson() => {
        'articles': [for (final a in articles) a.toJson()],
      };
}

bool _isHttpsUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

String? _nonEmpty(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

/// Throws rather than skipping a malformed entry: dropping it would lose that
/// block the next time the article is saved.
List<NewsBlock> _blocks(Object? value) {
  if (value == null) return const [];
  if (value is! List) throw const FormatException('"blocks" must be a list.');
  return [
    for (final b in value)
      if (b is Map<String, dynamic>)
        NewsBlock.fromJson(b)
      else
        throw const FormatException('Each block must be an object.'),
  ];
}
