import 'package:fc_core/fc_core.dart';

import '../../api/tool.dart';
import 'glob.dart';

/// What the user decided about a tool in `approvals.tools`, strictest last.
enum RuleEffect { allow, ask, deny }

/// The setting `approvals.tools`.
///
/// A key is a tool name, a pattern such as `calendar_*`, or a pattern with a
/// condition on one argument: `send_message(target=telegram:*)`. When several
/// keys match, the strictest counts. A value that is not understood counts as
/// `deny`, and a setting that is not an object denies everything: a mistake in
/// a safety rule must not open anything.
final class ToolRules {
  ToolRules._(this._rules);

  factory ToolRules.parse(Object? setting) {
    if (setting == null) return ToolRules._(const []);
    final map = asJsonMap(setting);
    if (map == null) {
      return ToolRules._([_Rule(wildcard('*'), null, RuleEffect.deny)]);
    }
    return ToolRules._([
      for (final MapEntry(:key, :value) in map.entries) _parse(key, value),
    ]);
  }

  final List<_Rule> _rules;

  static final RegExp _shape = RegExp(
    r'^\s*([^\s()]+)\s*(?:\((.*)\))?\s*$',
    dotAll: true,
  );

  static _Rule _parse(String key, Object? value) {
    final effect = value is String
        ? RuleEffect.values.asNameMap()[value.trim().toLowerCase()]
        : null;
    final match = _shape.firstMatch(key);
    if (match == null) return _Rule(wildcard('*'), null, RuleEffect.deny);
    final condition = match[2];
    if (condition == null) {
      return _Rule(wildcard(match[1]!), null, effect ?? RuleEffect.deny);
    }
    final equals = condition.indexOf('=');
    if (equals < 1) {
      return _Rule(wildcard(match[1]!), null, RuleEffect.deny);
    }
    return _Rule(wildcard(match[1]!), (
      argument: condition.substring(0, equals).trim(),
      pattern: wildcard(condition.substring(equals + 1).trim()),
    ), effect ?? RuleEffect.deny);
  }

  /// The strictest rule for a call. Without [arguments], only rules that hold
  /// for every call of the tool are looked at.
  RuleEffect? effectOn(ToolDescriptor tool, [JsonMap? arguments]) {
    RuleEffect? strictest;
    for (final rule in _rules) {
      if (!rule.covers(tool)) continue;
      if (rule.condition case final condition?) {
        if (arguments == null) continue;
        final value = arguments[condition.argument];
        final text = value is String ? value : canonicalJson(value);
        // A list matches when one of its items does: the strict reading for
        // `deny`, and the reason why `allow` also needs all of them.
        final items = value is List<Object?>
            ? [
                for (final item in value)
                  item is String ? item : canonicalJson(item),
              ]
            : [text];
        final matches = rule.effect == RuleEffect.allow
            ? items.isNotEmpty && items.every(condition.pattern.hasMatch)
            : items.any(condition.pattern.hasMatch);
        if (!matches) continue;
      }
      if (strictest == null || rule.effect.index > strictest.index) {
        strictest = rule.effect;
      }
    }
    return strictest;
  }

  /// Whether some call of [tool] may be allowed by a rule.
  bool mayAllow(ToolDescriptor tool) => _rules.any(
    (rule) => rule.effect == RuleEffect.allow && rule.covers(tool),
  );
}

final class _Rule {
  const _Rule(this.tool, this.condition, this.effect);

  final RegExp tool;
  final ({String argument, RegExp pattern})? condition;
  final RuleEffect effect;

  /// The tools of an MCP server can also be named by their toolset, such as
  /// `mcp-github` or `mcp-*`.
  bool covers(ToolDescriptor descriptor) =>
      tool.hasMatch(descriptor.name) ||
      (descriptor.toolset.startsWith('mcp-') &&
          tool.hasMatch(descriptor.toolset));
}
