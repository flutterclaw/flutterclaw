import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../auth/client_record.dart';
import '../../context.dart';
import '../auth/scopes.dart';
import '../wire/connection.dart';
import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';

/// Answers a request with its payload, which must be encodable as JSON. Null
/// answers `ok` without one.
///
/// Throws an [OpenClawError] to refuse. A `RuntimeRefusal` is translated, and
/// anything else is logged and answered with a generic text.
typedef MethodHandler = FutureOr<Object?> Function(MethodCall call);

/// A request that passed the checks of the table.
final class MethodCall {
  MethodCall({
    required this.from,
    required this.method,
    required this.params,
    required this.caller,
    required this._accept,
  });

  final OpenClawConnection from;
  final String method;
  final Params params;

  /// Who asks, with the permissions the owner grants at this moment.
  final Caller caller;
  final void Function(Object? payload) _accept;

  Principal get principal => caller.principal;

  ScopeSet get scopes => from.scopesNow;

  /// Whether the caller may manage the devices of others.
  ///
  /// The command line asks for the smallest scope a command needs, so what
  /// counts is also what the owner gave its device: it could come in again as
  /// an administrator without a question.
  bool get isByAdministrator {
    if (scopes.isAdmin) return true;
    final given = caller.client?.device?.roles['operator'] ?? const [];
    return principal.canAdminister && given.contains(Scope.admin);
  }

  OpenClawHub get hub => from.hub;

  GatewayContext get context => hub.context;

  ClawRuntime get runtime => hub.context.runtime;

  /// Answers now and once more when the handler returns, for requests that take
  /// long. Clients recognise the first answer by `status: "accepted"`.
  void accept(JsonMap payload) => _accept(payload);

  /// Runs [action] once the answer has left, such as ending the connection it
  /// goes through.
  void afterwards(void Function() action) => _afterwards.add(action);

  final List<void Function()> _afterwards = [];

  /// For the connection, after it sent the answer.
  void answered() {
    for (final action in _afterwards) {
      action();
    }
  }

  /// For methods whose scope depends on what is asked.
  void needs(String scope) {
    if (!scopes.allows(scope)) throw OpenClawError.missingScope(scope);
  }
}

/// A method of the protocol.
final class MethodEntry {
  const MethodEntry(
    this.name,
    this.handler, {
    required this.scope,
    required this.forOperators,
    required this.forNodes,
    required this.isAdvertised,
  });

  final String name;
  final MethodHandler handler;

  /// What an operator needs; [Scope.none] for nothing.
  final String scope;
  final bool forOperators;
  final bool forNodes;
  final bool isAdvertised;
}

/// Every method this gateway answers, and what it tells clients it can do.
///
/// Clients hide what is not advertised, so a method that cannot work here is
/// better left out than answered with an error.
final class MethodTable {
  final Map<String, MethodEntry> _entries = {};
  final Set<String> _events = {};
  final Set<String> _capabilities = {};

  /// Adds a method for operators that hold [scope].
  ///
  /// With [isAdvertised] false the method works but is not listed, for calls
  /// that clients make without looking, to which a neutral answer is cheaper
  /// than an error they retry.
  void add(
    String name,
    MethodHandler handler, {
    required String scope,
    bool alsoForNodes = false,
    bool isAdvertised = true,
  }) => _put(
    MethodEntry(
      name,
      handler,
      scope: scope,
      forOperators: true,
      forNodes: alsoForNodes,
      isAdvertised: isAdvertised,
    ),
  );

  /// Adds a method only nodes may call.
  void addForNodes(String name, MethodHandler handler) => _put(
    MethodEntry(
      name,
      handler,
      scope: Scope.none,
      forOperators: false,
      forNodes: true,
      isAdvertised: true,
    ),
  );

  /// Says that this gateway sends [events]. What an operator needs to receive
  /// them is in `eventGuards`.
  void announceEvents(Iterable<String> events) => _events.addAll(events);

  /// Promises behavior clients cannot derive from the lists of methods.
  void announceCapabilities(Iterable<String> names) =>
      _capabilities.addAll(names);

  MethodEntry? operator [](String name) => _entries[name];

  /// Every method, in order of registration.
  Iterable<MethodEntry> get entries => _entries.values;

  /// For `features` of the greeting.
  List<String> get advertised => [
    for (final entry in _entries.values)
      if (entry.isAdvertised) entry.name,
  ];
  List<String> get events => [..._events];
  List<String> get capabilities => [..._capabilities];

  /// The entry for a request, or the error of the reference when [role] or
  /// [scopes] do not allow it. Scopes are checked before the method is looked
  /// up, as there.
  ///
  /// The command line client may come with a key but without its identity, which
  /// gives it no scopes. [isUnknownDevice] then says how to get some.
  MethodEntry authorize(
    String name, {
    required bool isNode,
    required ScopeSet scopes,
    bool isUnknownDevice = false,
  }) {
    final entry = _entries[name];
    if (isNode) {
      if (entry == null || !entry.forNodes) {
        throw const OpenClawError.invalid('unauthorized role: node');
      }
      return entry;
    }
    if (entry != null && !entry.forOperators) {
      throw const OpenClawError.invalid('unauthorized role: operator');
    }
    final scope = entry?.scope ?? Scope.admin;
    if (!scopes.allows(scope)) {
      throw OpenClawError.missingScope(switch (scope) {
        // The narrow scopes are enough, but clients are asked for the usual.
        Scope.sessionsRead => Scope.read,
        Scope.sessionsWrite => Scope.write,
        _ => scope,
      }, hint: isUnknownDevice ? _pairFirst : null);
    }
    return entry ?? (throw OpenClawError.unknownMethod(name));
  }

  static const String _pairFirst =
      'this computer is not known yet: run openclaw tui once, choose Allow on '
      'the phone, and try again';

  void _put(MethodEntry entry) {
    if (_entries.containsKey(entry.name)) {
      throw StateError('${entry.name} is registered twice');
    }
    _entries[entry.name] = entry;
  }
}
