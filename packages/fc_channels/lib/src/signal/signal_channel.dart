import 'package:fc_core/fc_core.dart';

import 'package:fc_runtime/fc_runtime.dart' show MessageAct;

import '../adapter/channel_adapter.dart';
import 'signal_adapter.dart';
import 'signal_api.dart';

/// Signal, through a signal-cli-rest-api server that the owner runs.
final class SignalChannel implements ChannelKind {
  const SignalChannel({this.defaultUrl = ''});

  /// Used when the settings name no server. There is no public one.
  final String defaultUrl;

  @override
  String get id => 'signal';

  @override
  String get name => 'Signal';

  @override
  ChannelTraits get traits => const ChannelTraits(
    typingInterval: Duration(seconds: 10),
    canSync: true,
    changes: {...MessageAct.values},
  );

  @override
  List<ChannelField> get fields => const [
    ChannelField(
      key: 'url',
      label: 'Server address',
      help:
          'Where your signal-cli-rest-api runs; use HTTPS outside your own '
          'network. Prefer its normal or native mode: in json-rpc mode, '
          'messages sent while this phone is not connected are lost.',
      example: 'http://192.168.1.10:8080',
    ),
    ChannelField(
      key: 'number',
      label: 'Signal number',
      help:
          'The number the server is registered or linked with, with its '
          'country code. With your own number, write to "Note to Self".',
      example: '+34600000000',
    ),
    ChannelField(
      key: 'login',
      label: 'Proxy sign-in',
      help:
          'Only when a proxy in front of the server asks for one, as '
          'user:password.',
      isSecret: true,
      isRequired: false,
    ),
  ];

  @override
  Future<ChannelAccount> verify(ChannelSetup setup, CancelToken cancel) async {
    final api = _api(setup);
    await api.probe(cancel);
    return ChannelAccount(id: api.number, name: api.number);
  }

  @override
  SignalAdapter open(ChannelSetup setup) => SignalAdapter(
    api: _api(setup),
    http: setup.http,
    clock: setup.clock,
    phrases: setup.phrases,
  );

  SignalApi _api(ChannelSetup setup) {
    final url = setup.field('url');
    return SignalApi(
      http: setup.http,
      address: url.isEmpty ? defaultUrl : url,
      number: setup.field('number'),
      login: setup.field('login'),
    );
  }
}
