import 'dart:convert';

import 'package:rag_contracts/rag_contracts.dart';
import 'package:shelf/shelf.dart';

const jsonContentType = {'content-type': 'application/json; charset=utf-8'};

Response jsonResponse(int status, Object? body) => Response(
      status,
      body: jsonEncode(body),
      headers: jsonContentType,
    );

/// Every non-2xx response shares the [ApiError] shape, so the Flutter client
/// has exactly one error body to parse.
Response errorResponse(int status, String code, String message) =>
    jsonResponse(status, ApiError(code: code, message: message).toJson());
