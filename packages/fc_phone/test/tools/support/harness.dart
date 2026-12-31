import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

/// A fake phone with its tools and a workspace, torn down with the test.
final class Harness {
  Harness({
    bool isAndroid = true,
    LocalZone? zone,
    DateTime? now,
    PhrasesNow phrases = inEnglish,
    Uri Function(Uri address)? findSound,
    List<PhoneTool> more = const [],
    void Function(PhoneAbility ability)? onWanted,
  }) : clock = ManualClock(now ?? DateTime.utc(2027, 1, 4, 9)),
       zone = zone ?? RuleZone.centralEurope() {
    phone = FakePhone(isAndroid: isAndroid, time: clock);
    workspace = Directory.systemTemp.createTempSync('workspace_');
    final addresses = WebAddresses(
      lookup: (host) async => [
        InternetAddress(
          host.endsWith('.home.example') ? '192.168.1.1' : '93.184.216.34',
        ),
      ],
    );
    tools = PhoneTools(
      phone,
      tools: [
        ...deviceTools(
          addresses: addresses,
          findSound: (address, cancel) async {
            final refusal = await addresses.refusalOf(address);
            if (refusal != null) throw PhoneToolError(refusal);
            return findSound?.call(address) ?? address;
          },
        ),
        ...more,
      ],
      clock: clock,
      zone: this.zone,
      agentName: (id) => 'Ada',
      phrases: phrases,
      onWanted: onWanted,
    );
    addTearDown(() async {
      await tools.close();
      phone.dispose();
      workspace.deleteSync(recursive: true);
    });
  }

  final ManualClock clock;
  final LocalZone zone;
  late final FakePhone phone;
  late final PhoneTools tools;
  late final Directory workspace;

  /// Midnight plus time of day, on the wall.
  DateTime at(int month, int day, [int hour = 0, int minute = 0]) =>
      zone.instant(2027, month, day, hour, minute);

  HostTool? tool(String name) =>
      tools.tools.where((tool) => tool.descriptor.name == name).firstOrNull;

  Future<ToolResult> call(
    String name,
    Map<String, Object?> arguments, {
    CancelToken? cancel,
  }) => tools.run(_callOf(name, arguments, cancel));

  /// What the card of a call says.
  Future<ToolActionSummary> card(
    String name,
    Map<String, Object?> arguments, {
    CancelToken? cancel,
  }) => tools.describe(_callOf(name, arguments, cancel));

  HostToolCall _callOf(
    String name,
    Map<String, Object?> arguments,
    CancelToken? cancel,
  ) => HostToolCall(
    name: name,
    arguments: arguments,
    context: ToolContext(
      agentId: 'main',
      principal: Principal.owner,
      workspace: workspace.path,
      cancel: cancel ?? CancelToken(),
    ),
  );

  /// The JSON of a call that must succeed.
  Future<Map<String, Object?>> ok(
    String name,
    Map<String, Object?> arguments,
  ) async {
    final result = await call(name, arguments);
    expect(result.isError, isFalse, reason: result.text);
    return jsonDecode(result.text) as Map<String, Object?>;
  }

  /// The message of a call that must fail.
  Future<String> refused(String name, Map<String, Object?> arguments) async {
    final result = await call(name, arguments);
    expect(result.isError, isTrue, reason: result.text);
    return result.text;
  }

  File write(String path, String content) => File('${workspace.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
}

/// The objects of a list in a JSON answer.
List<Map<String, Object?>> objects(Object? list) =>
    (list! as List<Object?>).cast<Map<String, Object?>>();
