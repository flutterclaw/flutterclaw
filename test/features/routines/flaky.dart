import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/app/app.dart';
import 'package:flutterclaw/app/services/app_services.dart';

import '../../support/app_harness.dart';

/// The routines of a machine that can be made to fail or to take its time.
final class FlakyBook implements RoutineBook {
  FlakyBook(this.book);

  final FakeRoutineBook book;

  /// Thrown by the next call.
  Trouble? nextTrouble;

  /// While it is there, every call waits for it.
  Completer<void>? gate;

  final List<String> calls = [];

  Future<void> _check(String call) async {
    calls.add(call);
    await gate?.future;
    final trouble = nextTrouble;
    nextTrouble = null;
    if (trouble != null) throw trouble;
  }

  @override
  Live<List<Routine>> get all => book.all;

  @override
  Future<void> refresh() async {
    await _check('refresh');
  }

  @override
  Future<Routine> create(RoutineDraft draft) async {
    await _check('create ${draft.name}');
    return book.create(draft);
  }

  @override
  Future<Routine> save(Routine routine, RoutineDraft draft) async {
    await _check('save ${routine.id}');
    return book.save(routine, draft);
  }

  @override
  Future<void> setEnabled(Routine routine, {required bool enabled}) async {
    await _check('setEnabled ${routine.id} $enabled');
    await book.setEnabled(routine, enabled: enabled);
  }

  @override
  Future<void> delete(Routine routine) async {
    await _check('delete ${routine.id}');
    await book.delete(routine);
  }

  @override
  Future<void> run(Routine routine) async {
    await _check('run ${routine.id}');
    await book.run(routine);
  }

  @override
  Future<List<RoutineRun>> runs(Routine routine, {int limit = 20}) async {
    await _check('runs ${routine.id}');
    return book.runs(routine, limit: limit);
  }
}

/// This phone of [app], with [book] for its routines.
final class _FlakyMachine implements Machine {
  _FlakyMachine(this.machine, this.book);

  final FakeMachine machine;
  final FlakyBook book;

  @override
  String get id => machine.id;
  @override
  MachineKind get kind => machine.kind;
  @override
  Live<MachineInfo> get info => machine.info;
  @override
  Live<MachineLink> get link => machine.link;
  @override
  AgentBook get agents => machine.agents;
  @override
  ModelBook get models => machine.models;
  @override
  RoutineBook get routines => book;
  @override
  Live<List<Ask>> get asks => machine.asks;
  @override
  ChatHandle openChat(String agentId, String chatId) =>
      machine.openChat(agentId, chatId);
  @override
  void retry() => book.calls.add('retry');

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}

final class _FlakyFleet implements Fleet {
  _FlakyFleet(this.machine) : machines = LiveValue([machine]);

  final _FlakyMachine machine;

  @override
  final LiveValue<List<Machine>> machines;

  @override
  final LiveValue<List<Ask>> asks = LiveValue(const []);

  @override
  Machine? find(String machineId) => machineId == machine.id ? machine : null;

  @override
  Object? noSuchMethod(Invocation invocation) => null;
}

/// Shows the app with only this phone, whose routines go through the returned
/// [FlakyBook].
Future<FlakyBook> pumpFlaky(
  WidgetTester tester,
  TestApp app, {
  required Place at,
  void Function(FlakyBook book)? prepare,
  bool settle = true,
}) async {
  final book = FlakyBook(app.machine.routines!);
  prepare?.call(book);
  final base = app.services;
  final navigator = createNavigator(at);
  addTearDown(navigator.dispose);
  await tester.pumpFcWindow(
    (stage) => FlutterClawApp(
      services: AppServices(
        facts: base.facts,
        preferences: base.preferences,
        fleet: _FlakyFleet(_FlakyMachine(app.machine, book)),
        thisPhone: base.thisPhone,
        phone: base.phone,
        lending: base.lending,
        notices: base.notices,
        linux: base.linux,
        speech: base.speech,
        outside: base.outside,
        log: base.log,
        now: base.now,
      ),
      navigator: navigator,
      wrap: stage,
    ),
    settle: settle,
  );
  return book;
}
