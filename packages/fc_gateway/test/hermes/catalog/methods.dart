import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_gateway/src/hermes/methods/catalog.dart';
import 'package:fc_gateway/src/hermes/wire/hermes_client.dart';
import 'package:fc_gateway/src/hermes/wire/method_table.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'contract.dart';

final class _Client implements HermesClient {
  _Client(this.caller);

  @override
  Caller caller;

  @override
  bool isAttached(String sessionId) => false;

  @override
  bool get misreadsTurns => false;

  // Nothing in the catalog looks at the rest of a connection.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The methods of the catalog on a real runtime. Every answer is checked
/// against the published contract.
final class Methods {
  Methods._(this.phone, this.gateway) : table = MethodTable(gateway.context) {
    addCatalogMethods(table);
  }

  static Future<Methods> open({JsonMap config = const {}}) async {
    final phone = await TestRuntime.open(tearDown: addTearDown, config: config);
    final gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
    addTearDown(gateway.close);
    return Methods._(phone, gateway);
  }

  final TestRuntime phone;
  final ClawGateway gateway;
  final MethodTable table;

  static final Contract contract = Contract.parse(
    File('test/hermes/catalog/contract.json').readAsStringSync(),
  );

  /// A client that may talk to the agent but not change anything.
  static final Caller guest = Caller.of(
    ClientRecord(
      id: 'guest',
      kind: ClientKind.accessKey,
      label: 'Guest',
      createdAt: DateTime.utc(2027),
      canApprove: false,
      canAdminister: false,
    ),
  );

  Future<JsonMap> call(
    String method, [
    JsonMap params = const {},
    Caller caller = Caller.app,
  ]) async {
    final result = await table.dispatch(
      method,
      params,
      client: _Client(caller),
      home: phone.runtime.agents.defaultAgent,
    );
    final json = jsonDecode(jsonEncode(result)) as JsonMap;
    expect(contract.problems(method, json), isEmpty, reason: method);
    return json;
  }

  /// The error a request is answered with.
  Future<RpcError> refused(
    String method, [
    JsonMap params = const {},
    Caller caller = Caller.app,
  ]) async {
    try {
      await call(method, params, caller);
    } on RpcError catch (error) {
      return error;
    }
    return fail('$method $params was not refused');
  }
}
