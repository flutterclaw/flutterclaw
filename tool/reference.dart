// The tables of settings and tools in docs/, made from the code. It prints
// them, with --write puts them between their markers in the documents, and with
// --check fails when a document is out of date.
// ignore_for_file: avoid_print, implementation_imports
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/node/tool.dart'
    show NodesBinding, NodesTool;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/tools/policy/surface_policy.dart';
import 'package:fc_runtime/testing.dart';

const _documents = {'settings': 'configuration', 'tools': 'tools'};

const _words = {
  PolicyAnswer.allow: 'runs',
  PolicyAnswer.ask: 'asks',
  PolicyAnswer.onlyIfAllowed: 'if allowed',
  PolicyAnswer.deny: 'never',
};

/// These need the notifications of other apps or their screens, which only
/// Android has.
const _onlyAndroid = {'notifications', 'screen'};

/// Tools of the runtime with calls that count more or less than the tool.
/// Phone tools say it.
const _otherCalls = {
  'agent_manage': [ToolRisk.read, ToolRisk.control],
  'cronjob_manage': [ToolRisk.read, ToolRisk.outbound, ToolRisk.control],
  'email': [ToolRisk.readPrivate, ToolRisk.outbound],
  'http_request': [ToolRisk.read],
  'mcp_manage': [ToolRisk.read, ToolRisk.control],
  'nodes': [ToolRisk.read, ToolRisk.outbound],
  'send_message': [ToolRisk.read, ToolRisk.write],
  'skill_hub': [ToolRisk.read, ToolRisk.control],
};

Future<void> main(List<String> arguments) async {
  final runtime = await TestRuntime.open();
  // Without a messenger the tool for messages offers only a part of itself. The
  // name of this one is part of its description.
  runtime.runtime.attachChannels(FakeChannels(id: 'such as Telegram'));
  final Map<String, String> tables;
  try {
    tables = {
      'settings': _settings(runtime.runtime.config.schema),
      'tools': _tools(runtime.runtime),
    };
  } finally {
    await runtime.close();
  }
  if (arguments.isEmpty) return tables.values.forEach(print);
  final isWriting = arguments.contains('--write');
  for (final MapEntry(key: name, value: document) in _documents.entries) {
    final file = File('docs/$document.md');
    final path = file.path;
    final text = file.readAsStringSync();
    final begin = '<!-- $name:begin -->\n';
    final end = '<!-- $name:end -->';
    final from = text.indexOf(begin);
    final to = text.indexOf(end);
    if (from < 0 || to < from) {
      stderr.writeln('$path has no markers for the $name.');
      exitCode = 2;
      continue;
    }
    final updated = text.replaceRange(
      from + begin.length,
      to,
      '\n${tables[name]}\n',
    );
    if (updated == text) continue;
    if (isWriting) {
      file.writeAsStringSync(updated);
      print('Wrote $path');
    } else {
      stderr.writeln(
        '$path is out of date: dart run tool/reference.dart --write',
      );
      exitCode = 1;
    }
  }
}

String _settings(JsonMap schema) {
  final rows = StringBuffer('| Setting | Default | Meaning |\n|---|---|---|\n');
  void walk(String path, JsonMap node, [String about = '']) {
    final properties = node.object('properties');
    final each = node.object('additionalProperties');
    if (properties != null) {
      for (final MapEntry(:key, :value) in properties.entries) {
        walk(path.isEmpty ? key : '$path.$key', asJsonMap(value)!);
      }
    }
    if (each != null && each.object('properties') != null) {
      final part = switch (path.split('.').last) {
        'providers' ||
        'channels' ||
        'mcp_servers' ||
        'email_accounts' ||
        'stt' => '<id>',
        'groups' => '<chat id>',
        _ => '<name>',
      };
      walk('$path.$part', each);
    } else if (properties != null) {
      return;
    } else if (each != null && !path.endsWith('>')) {
      walk('$path.<name>', each, node.str('description') ?? '');
    } else {
      final choices = node['enum'];
      final low = node['minimum'];
      final high = node['maximum'];
      final meaning = [
        node.str('description') ?? about,
        if (choices is List) 'One of ${choices.map((c) => '`$c`').join(', ')}.',
        if (low != null && !'${node['description']}'.contains('$low'))
          high == null ? 'At least $low.' : '$low to $high.',
      ].join(' ');
      final fallback = switch (node['default']) {
        null => '',
        [] || '' => 'empty',
        final value => '`$value`',
      };
      rows.writeln('| `$path` | $fallback | ${_cell(meaning)} |');
    }
  }

  walk('', schema);
  return rows.toString();
}

String _tools(LocalRuntime runtime) {
  final found = <String, (ToolDescriptor, Set<String>)>{};
  final risks = <String, Set<ToolRisk>>{};
  void add(ToolDescriptor tool, [String? system]) {
    final entry = found.putIfAbsent(tool.name, () => (tool, <String>{}));
    if (system != null) entry.$2.add(system);
    (risks[tool.name] ??= {...?_otherCalls[tool.name]}).add(tool.risk);
  }

  for (final view in runtime.tools.toolsOf('default')) {
    add(view.descriptor);
  }
  for (final (system, isAndroid) in [('Android', true), ('iOS', false)]) {
    final phone = PhoneTools(
      FakePhone(isAndroid: isAndroid),
      tools: [
        ...deviceTools(),
        ...browserTools(),
        ScreenTool(),
        const PdfTool(),
        // It only asks when it is called.
        HostStatusTool(() => throw UnimplementedError()),
      ],
    );
    for (final tool in phone.tools) {
      add(tool.descriptor, system);
      // Where every action has its own risk, the one of the whole tool is only
      // a summary.
      final actions = tool.descriptor.parameters.object('properties');
      final values = actions?.object('action')?.strings('enum') ?? const [];
      if (values.isNotEmpty && values.every(tool.actionRisks.containsKey)) {
        risks[tool.descriptor.name]!.remove(tool.descriptor.risk);
      }
      risks[tool.descriptor.name]!.addAll(tool.actionRisks.values);
    }
  }
  // The gateway adds it while a device that helps is connected.
  add(NodesTool(NodesBinding(), runtime.media).descriptor);

  // The names the app shows on the page "What it can use".
  final arb = File('lib/words/arb/words_en.arb').readAsStringSync();
  final words = asJsonMap(jsonDecode(arb))!;
  final groups = <String, List<String>>{};
  final names = found.keys.toList()..sort();
  for (final name in names) {
    final (tool, systems) = found[name]!;
    var where = systems.length == 1 ? systems.single : '';
    if (_onlyAndroid.contains(name)) where = 'Android';
    String on(Surface surface) {
      if (tool.surfaces != null && !tool.surfaces!.contains(surface)) {
        return 'never';
      }
      final answers = {
        for (final risk in risks[name]!) policyOf(surface, risk),
      }.toList()..sort((a, b) => a.index.compareTo(b.index));
      return [for (final answer in answers) _words[answer]!].join(' / ');
    }

    final set = tool.toolset;
    final title = '${set[0].toUpperCase()}${set.substring(1)}';
    (groups[words.str('toolset$title') ?? title] ??= []).add(
      '| `$name` | ${_cell(_firstSentence(tool.description))} '
      '| ${on(Surface.app)} | ${on(Surface.scheduled)} | $where |',
    );
  }
  return [
    for (final group in groups.keys.toList()..sort())
      '### $group\n\n'
          '| Tool | What it does | In a chat | In a routine | Only on |\n'
          '|---|---|---|---|---|\n'
          '${groups[group]!.join('\n')}\n',
  ].join('\n');
}

String _firstSentence(String text) {
  final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final end = RegExp(r'(?<!e\.g|i\.e)\.(?= )').firstMatch(flat)?.end;
  return end == null ? flat : flat.substring(0, end);
}

String _cell(String text) => text.replaceAll('|', r'\|');
