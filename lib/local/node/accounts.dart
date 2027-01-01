import 'dart:async';

import 'package:fc_core/fc_core.dart' show Mutex;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_llm/fc_llm.dart' show bedrockEndpoint;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../api/accounts.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';
import 'own_server.dart';

final Logger _log = Logger('app.accounts');

/// The accounts at the companies whose models the agents use.
final class NodeAccounts implements Accounts {
  NodeAccounts(
    this._link, {
    required this._browse,
    required this._closeBrowser,
  });

  final NodeLink _link;

  /// Shows a page in the browser of the system. May complete only when the user
  /// has closed it.
  final Future<void> Function(Uri page) _browse;

  /// Closes that browser, if it is still open.
  final Future<void> Function() _closeBrowser;

  /// Two servers added at the same time could otherwise get the same id.
  final Mutex _adding = Mutex();

  late final Mirror<List<ProviderView>> _all = Mirror(
    const [],
    _accountsOf,
    isWorthTelling: _differ,
  );
  late final Mirror<DefaultModels> _models = Mirror(
    const DefaultModels(),
    _defaultsOf,
  );

  late final Mirror<bool> _china = Mirror(
    false,
    _isInChina,
    isWorthTelling: (before, after) => before != after,
  );

  List<Mirror<Object?>> get mirrors => [_all, _models, _china];

  static Stream<bool> _isInChina(LocalNode node) => mirrored(
    () => node.runtime.host.status.isInMainlandChina,
    [node.runtime.host.statusChanges],
  );

  /// A call that failed can be the first sign that a key does not work any
  /// more, and nothing announces that.
  static Stream<List<ProviderView>> _accountsOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.runtime.models.providers), [
        catalogChanges(node, const {Catalog.models, Catalog.config}),
        node.runtime.events.where((event) => event is TurnCompleted),
      ]);

  static Stream<DefaultModels> _defaultsOf(LocalNode node) => mirrored(
    () => DefaultModels(
      model: node.runtime.models.defaultModel,
      fallbacks: switch (node.runtime.models.defaultFallbacks) {
        final chosen? => List.unmodifiable(chosen),
        null => null,
      },
    ),
    [
      catalogChanges(node, const {Catalog.models, Catalog.config}),
    ],
  );

  static bool _differ(List<ProviderView> before, List<ProviderView> after) {
    if (before.length != after.length) return true;
    for (final (index, a) in before.indexed) {
      final b = after[index];
      if (a.id != b.id ||
          a.name != b.name ||
          a.baseUrl != b.baseUrl ||
          a.isConfigured != b.isConfigured ||
          a.accountLabel != b.accountLabel ||
          a.isSignedIn != b.isSignedIn ||
          _stateOf(a.keys) != _stateOf(b.keys) ||
          a.modelCount != b.modelCount ||
          a.hasCredit != b.hasCredit ||
          a.auth.length != b.auth.length ||
          a.problem?.failure != b.problem?.failure ||
          a.problem?.message != b.problem?.message) {
        return true;
      }
    }
    return false;
  }

  static String _stateOf(List<ProviderKey> keys) => [
    for (final key in keys)
      (key.id, key.label, key.isPaused, key.hasProblem, key.rest),
  ].join(' ');

  @override
  Live<List<ProviderView>> get all => _all.live;

  @override
  Live<DefaultModels> get models => _models.live;

  @override
  Live<bool> get isInMainlandChina => _china.live;

  @override
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks}) =>
      _link.change(
        (node) => node.runtime.models.setDefault(model, fallbacks: fallbacks),
      );

  @override
  Future<void> setFallbacks(List<ModelRef>? fallbacks) =>
      _link.change((node) => node.runtime.models.setFallbacks(fallbacks));

  @override
  Future<List<ModelInfo>> modelsOf(String providerId, {bool refresh = false}) =>
      _link.change(
        (node) => node.runtime.models.modelsOf(providerId, refresh: refresh),
      );

  @override
  Future<ProviderView> connect(
    String providerId, {
    String? key,
    bool reserve = false,
    String? region,
  }) => _link.change(
    _keyed(providerId, key, reserve ? KeyPlace.reserve : KeyPlace.only, region),
  );

  static Future<ProviderView> Function(LocalNode node) _keyed(
    String providerId,
    String? key,
    KeyPlace place,
    String? region,
  ) =>
      (node) => connectWithKey(
        node.runtime,
        providerId,
        key,
        place,
        address: region == null ? null : bedrockEndpoint(region),
      );

  @override
  Future<ProviderView> removeKey(String providerId, String keyId) =>
      _link.change((node) => node.runtime.models.removeKey(providerId, keyId));

  @override
  Future<ProviderView> changeKey(
    String providerId,
    String keyId, {
    String? name,
    bool? isPaused,
  }) => _link.change(
    (node) => node.runtime.models.changeKey(
      providerId,
      keyId,
      name: name,
      isPaused: isPaused,
    ),
  );

  @override
  Future<ProviderView> connectOwn({
    required String name,
    required Uri address,
    String? key,
    String? id,
  }) => _adding.run(() => _link.change(_connection(name, address, key, id)));

  static Future<ProviderView> Function(LocalNode node) _connection(
    String name,
    Uri address,
    String? key,
    String? id,
  ) =>
      (node) => connectOwnServer(
        node.runtime,
        name: name,
        address: address,
        key: key,
        id: id,
      );

  @override
  Future<ProviderView> check(String providerId) =>
      _link.change((node) => node.runtime.models.check(providerId));

  @override
  Stream<AccountSignIn> signIn(String providerId) => withEnd(
    _link.watch(_signIn(providerId)).map((step) {
      if (step case AccountInBrowser(:final page)) _open(page);
      return step;
    }),
    // The page that says "you can go back" is behind the user.
    () => _closeBrowser().catchError((Object error) {
      _log.warning('The browser did not close: ${error.runtimeType}');
    }),
  );

  @override
  Future<void> endedAt(String signInId, Uri address) =>
      _link.change(_ending(signInId, address));

  static Future<void> Function(LocalNode node) _ending(
    String signInId,
    Uri address,
  ) =>
      (node) => node.runtime.models.finishLogin(signInId, redirect: address);

  /// The page is shown to the user as well, so they can open it themselves when
  /// this fails.
  void _open(Uri page) => unawaited(
    Future.sync(() => _browse(page)).catchError((Object error) {
      _log.warning('The browser did not open: ${error.runtimeType}');
    }),
  );

  @override
  Future<void> disconnect(String providerId) =>
      _link.change((node) => node.runtime.models.disconnect(providerId));

  static Stream<AccountSignIn> Function(LocalNode node) _signIn(
    String providerId,
  ) =>
      (node) => _SignInRun(node.runtime, providerId).steps;
}

/// One sign-in, next to the agent.
///
/// A company may send the browser back to a server on this phone, which only
/// answers while the app runs. So the app asks to go on while the browser is in
/// front of it.
final class _SignInRun {
  _SignInRun(this._runtime, this._providerId);

  final ClawRuntime _runtime;
  final String _providerId;
  String? _loginId;
  bool _isGivenUp = false;

  late final StreamController<AccountSignIn> _steps = StreamController(
    onListen: () => unawaited(_run()),
    onCancel: _giveUp,
  );

  Stream<AccountSignIn> get steps => _steps.stream;

  Future<void> _giveUp() async {
    _isGivenUp = true;
    final id = _loginId;
    if (id != null) await _runtime.models.cancelLogin(id);
  }

  Future<void> _run() async {
    WorkLease? lease;
    try {
      final login = await _runtime.models.startLogin(_providerId);
      _loginId = login.id;
      if (_isGivenUp) return await _giveUp();
      lease = await _runtime.host.leases.acquire(WorkKind.transfer);
      if (_isGivenUp) return;
      // Listens before the browser can come back.
      final account = _runtime.models.finishLogin(login.id)..ignore();
      _steps.add(
        AccountInBrowser(id: login.id, page: login.url, code: login.userCode),
      );
      final connected = await account;
      _loginId = null;
      // The list of accounts shows it first.
      await Future<void>.delayed(Duration.zero);
      if (!_isGivenUp) _steps.add(AccountConnected(connected));
    } on Object catch (error, stack) {
      if (!_isGivenUp) _steps.addError(error, stack);
    } finally {
      _loginId = null;
      unawaited(lease?.release());
      unawaited(_steps.close());
    }
  }
}
