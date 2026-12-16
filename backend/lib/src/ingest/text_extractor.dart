import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';

/// Plain text pulled out of an uploaded file, with the media type we decided
/// it actually was.
class ExtractedDocument {
  const ExtractedDocument({required this.text, required this.mediaType});

  final String text;
  final String mediaType;
}

const _supportedMediaTypes = {
  'text/plain',
  'text/markdown',
  'text/x-markdown',
};

/// Extension is the primary signal: browsers routinely send `.md` files as
/// `application/octet-stream` or `text/x-markdown` depending on the platform,
/// so trusting the declared type alone rejects perfectly good uploads.
const _supportedExtensions = {
  'txt': 'text/plain',
  'text': 'text/plain',
  'md': 'text/markdown',
  'markdown': 'text/markdown',
};

/// Decodes an uploaded file to text, or throws an [ApiError] explaining why it
/// cannot.
///
/// Only UTF-8 text and Markdown for now. PDF needs a real extraction library
/// and is deliberately out of scope — a `415` naming the supported types is
/// more useful than silently indexing binary garbage.
ExtractedDocument extractText({
  required List<int> bytes,
  required String fileName,
  String? declaredContentType,
}) {
  final mediaType = _resolveMediaType(fileName, declaredContentType);

  final String decoded;
  try {
    decoded = utf8.decode(bytes);
  } on FormatException {
    throw const ApiError(
      code: 'not_utf8',
      message: 'The file is not valid UTF-8 text. Only UTF-8 .txt and .md files are supported.',
      status: 400,
    );
  }

  // A BOM survives utf8.decode and would otherwise land at the head of the
  // first chunk, where it is invisible in logs and confusing in citations.
  final text = decoded.startsWith('﻿') ? decoded.substring(1) : decoded;

  if (text.trim().isEmpty) {
    throw const ApiError(
      code: 'empty_document',
      message: 'The file contains no text.',
      status: 400,
    );
  }

  // Normalise line endings so chunk offsets are stable regardless of whether
  // the file came from Windows or elsewhere.
  return ExtractedDocument(
    text: text.replaceAll('\r\n', '\n'),
    mediaType: mediaType,
  );
}

String _resolveMediaType(String fileName, String? declaredContentType) {
  final extension = _extensionOf(fileName);
  final byExtension = _supportedExtensions[extension];
  if (byExtension != null) return byExtension;

  // No usable extension: fall back to what the client claimed.
  final declared = declaredContentType?.split(';').first.trim().toLowerCase();
  if (declared != null && _supportedMediaTypes.contains(declared)) return declared;

  throw ApiError(
    code: 'unsupported_media',
    message: 'Cannot read "$fileName"'
        '${declared == null ? '' : ' ($declared)'}. '
        'Supported types: .txt and .md (UTF-8). PDF support is not implemented yet.',
    status: 415,
  );
}

String _extensionOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return '';
  return fileName.substring(dot + 1).toLowerCase();
}
