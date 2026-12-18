/// The CSS a new article starts with.
///
/// Lengths are in `em` and `px` because the renderer
/// (`flutter_widget_from_html_core`) does not understand `rem`.
const kDefaultNewsCss = '''h1 {
  font-size: 2em;
  font-weight: bold;
  color: #1b4332;
  margin: 0 0 8px;
}

h2 {
  font-size: 1.4em;
  font-weight: 600;
  color: #2d6a4f;
  margin: 24px 0 8px;
}

p {
  font-size: 16px;
  line-height: 1.6;
  color: green;
  margin: 0 0 16px;
}

img {
  width: 100%;
  border-radius: 12px;
  margin: 16px 0;
}

.callout {
  background-color: #e9f5ee;
  border-left: 4px solid #2d6a4f;
  padding: 12px 16px;
  border-radius: 8px;
}
''';

/// What a block dropped from the palette says until the admin edits it.
const kPlaceholderText = 'text';
