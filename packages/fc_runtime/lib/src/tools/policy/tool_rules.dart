import 'package:fc_core/fc_core.dart';

import '../../api/catalog.dart' show RuleEffect;
import '../../api/tool.dart';
import '../tool_traits.dart';
import 'glob.dart';

/// The setting `approvals.tools`.
///
/// A key is the name of a tool or of a toolset, a pattern such as `calendar_*`,
/// or a pattern with a condition on one argument:
/// `send_message(target=telegram:*)`. When several
/// keys match, the strictest counts. A value that is not understood counts as
/// `deny`, and a setting that is not an object denies everything: a mistake in
/// a safety rule must not open anything.
final class ToolRules {
  ToolRules._(this._rules);

  factory ToolRules.parse(Object? setting) {
    if (setting == null) return ToolRules._(const []);
    final map = asJsonMap(setting);
    if (map == null) {
      return ToolRules._([_Rule(Glob('*'), null, RuleEffect.deny)]);
    }
    return ToolRules._([
      for (final MapEntry(:key, :value) in map.entries) _parse(key, value),
    ]);
  }

  final List<_Rule> _rules;

  /// Tools that do what an older one does as well. Whoever forbade that one, or
  /// wants to be asked about it, meant this too.
  static const Map<String, String> _does = {'make_document': 'write_file'};

  static final RegExp _shape = RegExp(
    r'^\s*([^\s()]+)\s*(?:\((.*)\))?\s*$',
    dotAll: true,
  );

  /// What one entry of the setting comes to: which tools it is about, or null
  /// when it is not understood and therefore forbids everything.
  static ({String? about, RuleEffect effect}) read(String key, Object? value) {
    final match = _shape.firstMatch(key);
    final rule = _parse(key, value);
    return (about: match == null ? null : key.trim(), effect: rule.effect);
  }

  static _Rule _parse(String key, Object? value) {
    final effect = RuleEffect.of(value);
    final match = _shape.firstMatch(key);
    if (match == null) return _Rule(Glob('*'), null, RuleEffect.deny);
    final condition = match[2];
    if (condition == null) {
      return _Rule(Glob(match[1]!), null, effect);
    }
    final equals = condition.indexOf('=');
    if (equals < 1) {
      return _Rule(Glob(match[1]!), null, RuleEffect.deny);
    }
    return _Rule(Glob(match[1]!), (
      argument: condition.substring(0, equals).trim(),
      pattern: Glob(condition.substring(equals + 1).trim()),
    ), effect);
  }

  /// The strictest rule for a call. Without [arguments], only rules that hold
  /// for every call of the tool are looked at.
  ///
  /// [names] has other spellings of the arguments. To forbid something, any
  /// spelling is enough. To allow it, what is really meant has to match, and
  /// not only what the model wrote.
  RuleEffect? effectOn(
    ToolDescriptor tool, [
    JsonMap? arguments,
    ArgumentNames names = const {},
  ]) => _strictest(_rules, tool, arguments, names);

  /// Whether the user has allowed exactly the addresses in [arguments], and not
  /// only the tool that opens them.
  bool allowsAddresses(
    ToolDescriptor tool,
    JsonMap arguments,
    ArgumentNames names,
  ) =>
      _strictest(
        _rules.where(
          (rule) =>
              rule.condition?.argument.toLowerCase().contains('url') ?? false,
        ),
        tool,
        arguments,
        names,
      ) ==
      RuleEffect.allow;

  static RuleEffect? _strictest(
    Iterable<_Rule> rules,
    ToolDescriptor tool,
    JsonMap? arguments,
    ArgumentNames names,
  ) {
    RuleEffect? strictest;
    // A rule of its own is newer than what was said about the other tool.
    final hasOwn = rules.any(
      (rule) =>
          rule.condition == null &&
          rule.tool.isLiteral &&
          rule.tool.matches(tool.name),
    );
    final older = hasOwn ? null : _does[tool.name];
    for (final rule in rules) {
      if (!rule.covers(tool) &&
          (older == null ||
              rule.effect == RuleEffect.allow ||
              !rule.tool.matches(older))) {
        continue;
      }
      if (rule.condition case final condition?) {
        if (arguments == null) continue;
        final written = _itemsOf(arguments[condition.argument]);
        final meant =
            names[condition.argument] ??
            [
              for (final item in written) [item],
            ];
        final matches = rule.effect == RuleEffect.allow
            ? meant.isNotEmpty &&
                  meant.every((item) => item.any(condition.pattern.matches))
            : written
                  .followedBy(_itemsOf(_trimmed(arguments[condition.argument])))
                  .followedBy(meant.expand((item) => item))
                  .any(condition.pattern.matches);
        if (!matches) continue;
      }
      if (strictest == null || rule.effect.index > strictest.index) {
        strictest = rule.effect;
      }
    }
    return strictest;
  }

  static List<String> _itemsOf(Object? value) => [
    for (final item in value is List<Object?> ? value : [value])
      item is String ? item : canonicalJson(item),
  ];

  /// Tools take no notice of blanks around a word, so none may hide what is
  /// forbidden.
  static Object? _trimmed(Object? value) => switch (value) {
    final String text => text.trim(),
    final List<Object?> list => [for (final item in list) _trimmed(item)],
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) '$key': _trimmed(value),
    },
    _ => value,
  };

  /// Whether some call of [tool] may be allowed by a rule.
  bool mayAllow(ToolDescriptor tool) => _rules.any(
    (rule) => rule.effect == RuleEffect.allow && rule.covers(tool),
  );
}

final class _Rule {
  const _Rule(this.tool, this.condition, this.effect);

  final Glob tool;
  final ({String argument, Glob pattern})? condition;
  final RuleEffect effect;

  /// A toolset is named in full, such as `files`. Only those of MCP servers can be
  /// meant by a pattern, such as `mcp-*`: `m*` is not about all that is in `media`.
  bool covers(ToolDescriptor descriptor) =>
      tool.matches(descriptor.name) ||
      (tool.isLiteral || descriptor.toolset.startsWith('mcp-')) &&
          tool.matches(descriptor.toolset);
}
