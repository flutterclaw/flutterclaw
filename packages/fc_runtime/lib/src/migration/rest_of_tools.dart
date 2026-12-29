import 'package:fc_core/fc_core.dart';

import '../tools/policy/glob.dart';
import 'legacy_tools.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';

/// The tools somebody had turned off in version 1.
///
/// 2.0.0 turned off more than that, because its rules were for whole tools, and
/// less, because it did not have every tool there is. Its rules give way to those
/// that say the same as in version 1, unless the user has done something about
/// the same tools since.
final class RestOfTools {
  RestOfTools(this._trial, this._home, this._plan);

  static const List<String> _path = ['approvals', 'tools'];
  static const String _off = 'deny';

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  void run() {
    final setting = _home.valueAt(_path);
    final there = asJsonMap(setting);
    // Whatever this is, it forbids everything.
    if (setting != null && there == null) return;
    _refine(there ?? const {});
  }

  void _refine(JsonMap there) {
    final off = _trial.config.section('tools').strings('disabled').toSet();
    final written = {
      for (final tool in off) ...[
        ...rulesOf200(tool),
        ..._trial.settings.rulesOfServers(tool),
      ],
    };
    final own = there.keys.where((rule) => !written.contains(rule)).toList();
    bool isAsWritten(String tool) {
      final before = rulesOf200(tool);
      return before.every((rule) => there[rule] == _off) &&
          !before
              .followedBy(successorsOf(tool))
              .any((rule) => own.any((other) => _meet(rule, other)));
    }

    final wanted = <String>{};
    final replaced = <String>{};
    for (final tool in off) {
      if (isAsWritten(tool)) {
        wanted.addAll(successorsOf(tool));
        replaced.addAll(rulesOf200(tool));
        if (successorsOf(tool).isNotEmpty) _isOff(tool);
      } else {
        wanted.addAll(rulesOf200(tool));
      }
    }
    for (final rule in replaced.difference(wanted)) {
      _plan.changeConfig([..._path, rule], was: _off, now: null);
    }
    for (final rule in wanted.where((rule) => !written.contains(rule))) {
      _plan.changeConfig([..._path, rule], now: _off);
    }
  }

  /// Turns off the tools of [services], which came with this plan, that were off
  /// in version 1.
  void ofServices(Set<String> services) {
    for (final tool in _trial.config.section('tools').strings('disabled')) {
      for (final rule in _trial.settings.rulesOfServers(tool, only: services)) {
        _plan.changeConfig([..._path, rule], now: _off);
        _isOff(tool);
      }
    }
  }

  /// 2.0.0 said that it had nothing for [tool].
  void _isOff(String tool) =>
      _plan.settle(MigrationNoticeKind.toolRuleDropped, 'tool', tool);

  /// Whether two rules can be about the same tool.
  static bool _meet(String rule, String other) {
    final (one, two) = (_toolsOf(rule), _toolsOf(other));
    return Glob(one).matches(two) || Glob(two).matches(one);
  }

  static String _toolsOf(String rule) => rule.split('(').first.trim();
}
