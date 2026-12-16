/// Supplies an [http.Client] that can actually stream a response body.
///
/// This exists because of one platform difference that is easy to lose a day
/// to: on web, `package:http`'s default client is XHR-backed and buffers the
/// entire body, so a Server-Sent Events stream arrives in a single lump when
/// the request finishes. The backend looks broken and is not.
///
/// The IO implementation streams natively; the web one uses the Fetch API.
export 'streaming_http_client_io.dart'
    if (dart.library.js_interop) 'streaming_http_client_web.dart';
