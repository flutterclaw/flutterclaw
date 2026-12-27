import '../http/transport.dart';
import 'api_client.dart';
import 'api_files.dart';
import 'api_jobs.dart';
import 'api_sessions.dart';
import 'api_settings.dart';

/// The REST calls of a Hermes server: lists, settings and files.
///
/// They work without a connection, which makes them right for the screens
/// around the chat. Methods throw [HermesApiError] for a refusal,
/// `HermesUnsupported` if the server is too old, and `HermesFailure` if it
/// cannot be reached or wants a sign-in.
final class HermesApi {
  factory HermesApi(HermesTransport transport) =>
      HermesApi._(ApiClient(transport));

  HermesApi._(this.client)
    : sessions = ApiSessions(client),
      settings = ApiSettings(client),
      jobs = ApiJobs(client),
      files = ApiFiles(client);

  /// For endpoints without a method here.
  final ApiClient client;
  final ApiSessions sessions;
  final ApiSettings settings;
  final ApiJobs jobs;
  final ApiFiles files;
}
