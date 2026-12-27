import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/hermes/methods/session_methods.dart';
import 'package:fc_gateway/src/hermes/wire/params.dart';
import 'package:test/test.dart';

import 'decisions.dart';
import 'methods.dart';

void main() {
  final contract = Methods.contract;
  final refusedNames = [for (final names in absent.values) ...names];

  test('every published method has exactly one decision', () {
    final decided = [
      ...servedByCatalog,
      ...decidedWithSessions,
      ...refusedNames,
    ];
    expect(decided.length, decided.toSet().length, reason: 'decided twice');
    expect(decided.toSet().difference(contract.methods), isEmpty);
    expect(contract.methods.difference(decided.toSet()), isEmpty);
  });

  test('what sessions add is what the table leaves to them', () async {
    final catalog = await Methods.open();
    addSessionMethods(
      catalog.table,
      questions: () => fail('not needed to register'),
    );
    final added = {for (final method in catalog.table.methods) method.name}
        .difference(servedByCatalog);
    expect(added.difference(decidedWithSessions), isEmpty, reason: 'extra');
    expect(decidedWithSessions.difference(added), isEmpty, reason: 'missing');
  });

  test('clients get an answer to what they ask on their own', () {
    final unknown = askedByClients.difference({
      ...servedByCatalog,
      ...decidedWithSessions,
    });
    expect(unknown, toleratedByClients.keys.toSet());
  });

  group('the catalog', () {
    late Methods catalog;

    setUp(() async => catalog = await Methods.open());

    test('registers what the table says and nothing else', () {
      expect(
        {for (final method in catalog.table.methods) method.name},
        {...servedByCatalog},
      );
    });

    test('refuses bad parameters the way each generation does', () {
      for (final method in catalog.table.methods) {
        expect(
          method.family,
          contract.canonical.contains(method.name)
              ? MethodFamily.canonical
              : MethodFamily.shared,
          reason: method.name,
        );
      }
    });

    test('answers absent methods with method not found', () async {
      for (final name in refusedNames) {
        final error = await catalog.refused(name);
        expect(error.code, RpcError.methodNotFoundCode, reason: name);
        expect(error.message, startsWith('unknown method: $name'));
      }
    });

    test('never fails on parameters it did not ask for', () async {
      const junk = {'session_id': 7, 'name': <Object?>[], 'zzz': true};
      for (final name in servedByCatalog) {
        final error = await catalog.refused(name, junk);
        expect(error.code, anyOf(4000, 4001), reason: name);
      }
    });

    test('never fails on empty parameters', () async {
      for (final name in servedByCatalog) {
        try {
          await catalog.call(name);
        } on RpcError catch (error) {
          expect(error.code, isNot(RpcError.internalErrorCode), reason: name);
        }
      }
    });
  });
}
