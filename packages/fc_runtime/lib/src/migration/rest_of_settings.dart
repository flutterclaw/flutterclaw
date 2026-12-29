import 'package:fc_core/fc_core.dart';

import '../services/mail/mail_settings.dart';
import '../services/skills/skill_hub_account.dart';
import 'lived_home.dart';
import 'migration_report.dart';
import 'rest_plan.dart';
import 'rest_trial.dart';
import 'settings_import.dart';

/// Settings of version 1 for which 2.0.0 had no place. One that is there by now
/// is the user's.
final class RestOfSettings {
  RestOfSettings(this._trial, this._home, this._plan, this._readSecret);

  final RestTrial _trial;
  final LivedHome _home;
  final RestPlan _plan;

  /// Reads the keychain of this version.
  final Future<String?> Function(String name) _readSecret;

  JsonMap get _settings => _trial.settings.settings;

  Future<void> run() async {
    _gateway();
    _fill(['memory', 'flush_min_turns']);
    for (final key in const ['model', 'voice']) {
      _fill(['voice_call', key]);
    }
    _mail();
    for (final MapEntry(:key, :value) in _trial.webTasks.entries) {
      if (_home.meta.read(key) == null) _plan.meta[key] = value;
    }
    const hub = SkillHubAccount.secretName;
    final token = _trial.secrets.collected[hub];
    if (token != null && await _readSecret(hub) == null) {
      _plan.secrets[hub] = token;
    }
  }

  void _gateway() {
    _fill(['gateway', 'peer_api']);
    // Whoever turned the gateway off has decided about the network as well.
    const isOn = ['gateway', 'enabled'];
    final isAsBefore =
        _home.valueAt(isOn) == LivedHome.valueIn(_settings, isOn);
    if (isAsBefore && _fill(['gateway', 'lan'])) {
      _plan.notices.add(
        MigrationNotice(MigrationNoticeKind.gatewayStaysOpen, {'again': true}),
      );
    }
    const kind = MigrationNoticeKind.gatewayKeyIsShort;
    if (_trial.journal.notices.any((notice) => notice.kind == kind)) {
      // 2.0.0 did not take it.
      _plan.takeSecret(_trial, SettingsImport.gatewayTokenName);
      _plan.addNotices(_trial, kind);
    }
  }

  bool _fill(List<String> path) {
    final value = LivedHome.valueIn(_settings, path);
    if (value == null || _home.valueAt(path) != null) return false;
    _plan.changeConfig(path, now: value);
    return true;
  }

  void _mail() {
    const section = MailSettings.section;
    if (_home.valueAt([section]) != null) return;
    for (final MapEntry(key: id, :value)
        in (_settings.object(section) ?? const {}).entries) {
      _plan
        ..changeConfig([section, id], now: value)
        ..takeSecret(_trial, MailSettings.secretOf(id))
        ..takeMeta(_trial, MailSettings.storedBondKeyOf(id));
    }
    _plan
      ..addNotices(_trial, MigrationNoticeKind.mailAccountUnusable)
      ..addNotices(
        _trial,
        MigrationNoticeKind.secretMissing,
        about: {'kind': 'email'},
      );
  }
}
