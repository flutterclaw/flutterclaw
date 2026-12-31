import 'dart:async';
import 'dart:io';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:meta/meta.dart';

import 'whatsapp_opener.dart';
import 'whatsapp_version1.dart';

/// Where a node keeps its data and what it calls itself.
@immutable
final class NodeOptions {
  const NodeOptions({
    required this.home,
    required this.version,
    this.cacheDirectory,
    this.version1Documents,
  });

  /// Data directory. Created if needed.
  final String home;

  /// Version of the app.
  final String version;

  /// For things that can be downloaded again. Null keeps them in [home].
  final String? cacheDirectory;

  /// The documents directory, in which version 1 kept its data. Null where
  /// there was no version 1.
  final String? version1Documents;
}

/// Everything that makes a phone an agent others can talk to, in one isolate.
final class LocalNode {
  LocalNode._({
    required this.runtime,
    required this.gateway,
    required this.channels,
    required this._http,
    required this._services,
    required this.version1WhatsApp,
  });

  /// Opens the data in [NodeOptions.home] and starts to work.
  ///
  /// [configure] is merged into the configuration before the gateway opens its
  /// ports. [whatsApp] makes the client of WhatsApp, without which the phone
  /// does not offer it. [llm], [clock] and [channelKinds] are for tests.
  static Future<LocalNode> start(
    NodeOptions options, {
    required HostServices host,
    JsonMap configure = const {},
    LlmBackendFactory? llm,
    Clock clock = const SystemClock(),
    WhatsAppFactory? whatsApp = linkedWhatsApp,
    List<ChannelKind>? channelKinds,
  }) async {
    final client = IOClient(
      HttpClient()
        ..connectionTimeout = const Duration(seconds: 20)
        // Reused within a turn, closed soon after it: an open connection wakes
        // the radio when the other side closes it.
        ..idleTimeout = const Duration(seconds: 15),
    );
    final services = ServiceClient();
    LocalRuntime? runtime;
    ClawGateway? gateway;
    LocalChannelHub? channels;
    Version1WhatsApp? version1;
    try {
      runtime = await LocalRuntime.open(
        home: options.home,
        host: host,
        version: options.version,
        httpClient: client,
        clock: clock,
        llm:
            llm ??
            ({
              required providers,
              required credentials,
              required environment,
            }) => LlmRouter(
              providers: providers,
              credentials: credentials,
              environment: environment,
              http: client,
              clock: clock,
              cacheDirectory: options.cacheDirectory ?? '${options.home}/cache',
              phoneModel: host.phoneModel,
            ),
      );
      if (configure.isNotEmpty) await runtime.config.patch(configure);
      if (options.version1Documents case final documents?
          when whatsApp != null) {
        final config = runtime.config;
        version1 = Version1WhatsApp(
          documents: documents,
          database: whatsAppDatabase(options.home),
          key: () => whatsAppStoreKey(host.secrets),
          settings: () => asJsonMap(config.value('channels.whatsapp')),
          turnOn: (settings) =>
              channels!.configure('whatsapp', settings: settings),
        );
      }
      gateway = ClawGateway(
        runtime: runtime,
        clients: ClientStore(
          GatewayDb.open('${options.home}/gateway.db'),
          clock: clock,
        ),
        clock: clock,
      );
      channels = LocalChannelHub(
        runtime,
        kinds:
            channelKinds ??
            [
              if (whatsApp != null)
                WhatsAppChannel(
                  whatsAppOpener(
                    whatsApp,
                    home: options.home,
                    host: host,
                    clock: clock,
                    beforeOpening: version1?.bringOver,
                  ),
                ),
              const TelegramChannel(),
              const SignalChannel(),
              const DiscordChannel(),
              const SlackChannel(),
            ],
        http: services,
        clock: clock,
      );
      runtime.attachChannels(channels);
      await gateway.start();
      await channels.start();
      version1?.follow(channels);
      return LocalNode._(
        runtime: runtime,
        gateway: gateway,
        channels: channels,
        http: client,
        services: services,
        version1WhatsApp: version1,
      );
    } on Object {
      await version1?.close();
      await channels?.close();
      await gateway?.close();
      await runtime?.close(grace: Duration.zero);
      services.close();
      client.close();
      rethrow;
    }
  }

  final LocalRuntime runtime;
  final ClawGateway gateway;
  final LocalChannelHub channels;

  /// Null without WhatsApp, and where there was no version 1.
  final Version1WhatsApp? version1WhatsApp;
  final http.Client _http;
  final ServiceClient _services;
  Future<void>? _closing;

  /// The app leaves the screen on a platform that is about to freeze it. Says
  /// goodbye to those connected, who would otherwise wait for an answer, and
  /// completes when it has.
  Future<void> suspend() =>
      Future.wait([gateway.suspend(), channels.suspend()]);

  /// The app runs again.
  Future<void> resume() => Future.wait([gateway.resumed(), channels.resume()]);

  /// The phone joined or left a network. Completes when the gateway has followed;
  /// the channels need some seconds to find out which connections are gone.
  Future<void> networkChanged() {
    unawaited(channels.networkChanged());
    return gateway.networkChanged();
  }

  /// Finishes what runs, for at most [grace], and closes everything.
  Future<void> close({Duration grace = const Duration(seconds: 3)}) =>
      _closing ??= _close(grace);

  Future<void> _close(Duration grace) async {
    // From the outside in, so that nobody asks a runtime that is gone.
    await gateway.close();
    await version1WhatsApp?.close();
    await channels.close();
    await runtime.close(grace: grace);
    _services.close();
    _http.close();
  }
}

/// A value that changes: what [read] gives now, and again after every event of
/// [changes].
Stream<R> following<R>(R Function() read, Stream<Object?> changes) async* {
  // Listening first, so that a change while the first value is on its way is
  // not missed.
  final later = StreamController<void>();
  final subscription = changes.listen(
    later.add,
    onError: later.addError,
    onDone: later.close,
  );
  try {
    yield read();
    await for (final _ in later.stream) {
      yield read();
    }
  } finally {
    await subscription.cancel();
  }
}
