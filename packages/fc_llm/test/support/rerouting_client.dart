import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// Sends what is meant for [host] to a server on this machine, for code that
/// treats the address of a provider as proof of who it is.
final class ReroutingClient extends http.BaseClient {
  ReroutingClient(this.host, this.origin);

  final String host;
  final Uri origin;
  final http.Client _inner = IOClient();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.host != host) return _inner.send(request);
    final original = request as http.AbortableRequest;
    return _inner.send(
      http.AbortableRequest(
          original.method,
          original.url.replace(
            scheme: origin.scheme,
            host: origin.host,
            port: origin.port,
          ),
          abortTrigger: original.abortTrigger,
        )
        ..followRedirects = original.followRedirects
        ..headers.addAll(original.headers)
        ..bodyBytes = original.bodyBytes,
    );
  }

  @override
  void close() => _inner.close();
}
