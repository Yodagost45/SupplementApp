import 'package:http/http.dart' as http;

/// On IO platforms the default client already streams response bodies.
http.Client createStreamingHttpClient() => http.Client();
