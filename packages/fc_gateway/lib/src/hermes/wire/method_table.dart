import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../auth/client_record.dart';
import '../../context.dart';
import '../encode/names.dart';
import 'hermes_client.dart';
import 'params.dart';
import 'refusals.dart';

/// Runs a request. What it returns becomes `result`.
///
/// It refuses by throwing an [RpcError] (see `refusals.dart`) or by letting a
/// [RuntimeRefusal] of the runtime pass. Anything else it throws is a defect and
/// reaches the client as "internal error".
typedef MethodHandler = FutureOr<Object?> Function(HermesCall call);

/// A request whose parameters were checked against the method's [ParamList].
final class HermesCall {
  HermesCall({
    required this.method,
    required this.params,
    required this.context,
    required this.client,
    required this.agent,
    this.namesAgent = false,
    this._afterwards,
  });

  final String method;

  /// Without nulls and without `profile`.
  final JsonMap params;
  final GatewayContext context;
  final HermesClient client;

  /// The agent named by `profile`, or the one of the connection.
  final AgentProfile agent;

  /// Whether the request itself named [agent].
  final bool namesAgent;

  final List<void Function()>? _afterwards;

  /// Runs [action] once the answer has been sent, whatever it is.
  void afterAnswer(void Function() action) => _afterwards?.add(action);

  ClawRuntime get runtime => context.runtime;
  Caller get caller => client.caller;
  Principal get principal => client.caller.principal;

  bool has(String name) => params.containsKey(name);

  /// The readers with a plain name are for required parameters.
  String text(String name) => optText(name) ?? (throw _bad(name));
  int whole(String name) => optWhole(name) ?? (throw _bad(name));
  JsonMap object(String name) => optObject(name) ?? (throw _bad(name));

  String? optText(String name) => params.str(name);

  int? optWhole(String name) => switch (params[name]) {
    final int value => value,
    _ => null,
  };

  double? optNumber(String name) => params.number(name);

  bool flag(String name, {bool orElse = false}) =>
      params.flag(name, orElse: orElse);

  bool? optFlag(String name) => params.boolean(name);

  JsonMap? optObject(String name) => params.object(name);

  /// Null when absent. Refuses a list with anything but strings in it.
  List<String>? optTexts(String name) {
    if (!has(name)) return null;
    final items = params.list(name);
    final texts = items.whereType<String>().toList();
    return texts.length == items.length ? texts : throw _bad(name);
  }

  /// Refuses unless the caller may change agents, providers and settings.
  void requireAdmin() {
    if (!runtime.interactions.mayAdminister(principal)) {
      throw permissionDenied();
    }
  }

  /// The session a request names, as this client may see it. Follows
  /// compactions and resets, and refuses with `not_found` when the session does
  /// not exist or belongs to another agent than the request names.
  SessionRecord session([String parameter = 'session_id']) {
    final id = text(parameter);
    final found = runtime.sessions.find(id);
    if (found == null) throw notFound();
    if (namesAgent && found.agentId != agent.id) throw notFound();
    return runtime.sessions.find(runtime.sessions.resolve(id)) ?? found;
  }

  /// Like [session], and refuses a client that did not resume it.
  SessionRecord attachedSession() {
    if (!client.isAttached(text('session_id'))) throw notAttached();
    return session();
  }

  RpcError _bad(String name) => invalidParams(fields: [name]);
}

/// A method of the protocol.
final class HermesMethod {
  const HermesMethod({
    required this.name,
    required this.params,
    required this.family,
    required this.needsAdmin,
    required this.isOrdered,
    required this.isAnsweredFirst,
    required this.handler,
  });

  final String name;
  final ParamList params;
  final MethodFamily family;
  final bool needsAdmin;

  /// Whether calls that name the same session wait for each other.
  final bool isOrdered;

  /// Whether the client hears the answer before any event of what it caused.
  final bool isAnsweredFirst;
  final MethodHandler handler;
}

/// Every method the gateway serves over `/api/ws`.
final class MethodTable {
  MethodTable(this._context);

  final GatewayContext _context;
  final Map<String, HermesMethod> _methods = {};

  Iterable<HermesMethod> get methods => _methods.values;

  HermesMethod? operator [](String name) => _methods[name];

  /// Registers [name]. `profile` is taken by every method and must not be
  /// declared.
  ///
  /// [family] is `canonical` for names in `CANONICAL_METHODS` of the published
  /// contract and `shared` for the others. [needsAdmin] refuses callers that may
  /// not change settings with `permission_denied`. A method that names a
  /// session waits for earlier calls about the same session unless [isOrdered]
  /// is false, which suits what has to overtake a slow one. [isAnsweredFirst]
  /// is for a call after which a client drops the answer when an event has
  /// already told it that the matter is closed.
  void add(
    String name, {
    Map<String, Param> required = const {},
    Map<String, Param> optional = const {},
    MethodFamily family = MethodFamily.canonical,
    bool needsAdmin = false,
    bool isOrdered = true,
    bool isAnsweredFirst = false,
    required MethodHandler handler,
  }) {
    if (_methods.containsKey(name)) {
      throw StateError('$name is registered twice');
    }
    _methods[name] = HermesMethod(
      name: name,
      params: ParamList(required: required, optional: optional),
      family: family,
      needsAdmin: needsAdmin,
      isOrdered: isOrdered,
      isAnsweredFirst: isAnsweredFirst,
      handler: handler,
    );
  }

  /// Checks a request and runs it. [home] is the agent of the connection, used
  /// when the request names none. Throws only [RpcError] for what the client
  /// did wrong. The caller runs [afterwards] when the answer is out.
  Future<Object?> dispatch(
    String name,
    JsonMap params, {
    required HermesClient client,
    required AgentProfile home,
    List<void Function()>? afterwards,
  }) async {
    final wanted = params['profile'];
    final namesAgent = wanted is String && wanted.isNotEmpty;
    final agent = namesAgent ? agentNamed(_context.runtime, wanted) : home;
    if (agent == null) throw refusal('profile_mismatch');
    final method = _methods[name];
    if (method == null) throw unknownMethod(name);
    final checked = method.params.check(name, method.family, {
      for (final MapEntry(:key, :value) in params.entries)
        // One of the wrong type is left in, to be refused with the others.
        if (key != 'profile' || (value != null && value is! String)) key: value,
    });
    if (method.needsAdmin &&
        !_context.runtime.interactions.mayAdminister(client.caller.principal)) {
      throw permissionDenied();
    }
    try {
      return await method.handler(
        HermesCall(
          method: name,
          params: checked,
          context: _context,
          client: client,
          agent: agent,
          namesAgent: namesAgent,
          afterwards: afterwards,
        ),
      );
    } on RuntimeRefusal catch (refused) {
      throw _readable(wireRefusal(refused), name, client);
    } on RpcError catch (refused) {
      throw _readable(refused, name, client);
    }
  }

  /// See [HermesClient.misreadsTurns].
  static RpcError _readable(
    RpcError refused,
    String name,
    HermesClient client,
  ) {
    const turn = 'execution_generation';
    final details = refused.details;
    return details.containsKey(turn) &&
            _turnControls.contains(name) &&
            client.misreadsTurns
        ? RpcError(
            refused.code,
            refused.message,
            data: {...details}..remove(turn),
          )
        : refused;
  }

  static const Set<String> _turnControls = {
    'session.interrupt',
    'session.steer',
    'session.redirect',
    'approval.respond',
    'clarify.respond',
    'prompt.cancel',
  };
}
