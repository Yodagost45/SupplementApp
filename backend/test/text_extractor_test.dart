import 'dart:convert';

import 'package:rag_backend/rag_backend.dart';
import 'package:rag_contracts/rag_contracts.dart';
import 'package:test/test.dart';

void main() {
  ExtractedDocument extract(String text, String name, [String? contentType]) => extractText(
        bytes: utf8.encode(text),
        fileName: name,
        declaredContentType: contentType,
      );

  test('reads .txt and .md by extension', () {
    expect(extract('hello', 'notes.txt').mediaType, 'text/plain');
    expect(extract('# hello', 'notes.md').mediaType, 'text/markdown');
    expect(extract('# hello', 'NOTES.MARKDOWN').mediaType, 'text/markdown');
  });

  test('trusts the extension over a vague declared type', () {
    // Browsers frequently upload .md as application/octet-stream; refusing
    // those would reject perfectly readable files.
    final document = extract('# hi', 'notes.md', 'application/octet-stream');

    expect(document.mediaType, 'text/markdown');
  });

  test('falls back to the declared type when there is no extension', () {
    expect(extract('hello', 'README', 'text/plain; charset=utf-8').mediaType, 'text/plain');
  });

  test('rejects an unsupported type with 415 and names what works', () {
    expect(
      () => extract('%PDF-1.7', 'paper.pdf', 'application/pdf'),
      throwsA(isA<ApiError>()
          .having((e) => e.code, 'code', 'unsupported_media')
          .having((e) => e.status, 'status', 415)
          .having((e) => e.message, 'message', contains('.txt and .md'))),
    );
  });

  test('rejects bytes that are not UTF-8', () {
    expect(
      () => extractText(bytes: [0xFF, 0xFE, 0x00, 0x9C], fileName: 'notes.txt'),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'not_utf8')),
    );
  });

  test('rejects an empty or whitespace-only file', () {
    expect(
      () => extract('', 'notes.txt'),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'empty_document')),
    );
    expect(
      () => extract('  \n\n ', 'notes.txt'),
      throwsA(isA<ApiError>().having((e) => e.code, 'code', 'empty_document')),
    );
  });

  test('strips a BOM so it cannot leak into the first chunk', () {
    expect(extract('﻿Vitamin D', 'notes.txt').text, 'Vitamin D');
  });

  test('normalises CRLF so offsets do not depend on the authoring platform', () {
    expect(extract('a\r\nb\r\nc', 'notes.txt').text, 'a\nb\nc');
  });

  test('keeps unicode intact', () {
    expect(extract('Ω 5 µg — café 日本語', 'notes.txt').text, 'Ω 5 µg — café 日本語');
  });
}
