import 'package:fetch_client/fetch_client.dart';
import 'package:http/http.dart' as http;

/// On web, `package:http` falls back to an XHR client that buffers the whole
/// response before handing it over, which silently defeats SSE. The Fetch API
/// exposes the body as a real stream, so `/recommend` arrives incrementally.
http.Client createStreamingHttpClient() => FetchClient(
      // The package default is RequestMode.noCors, which would make every
      // cross-origin call to the backend fail with an opaque, unreadable
      // response rather than a useful error.
      mode: RequestMode.cors,
    );
