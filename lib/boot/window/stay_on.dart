import 'dart:async';

import 'package:fc_client/fc_client.dart' show Trouble;
import 'package:fc_design/fc_design.dart' show showFcConfirm;
import 'package:logging/logging.dart';

import '../../app/state/preferences.dart' show Preference, Preferences;
import '../../host/phone_host.dart' show Availability;
import '../../local/this_phone.dart' show PhoneReady;
import '../core/app_core.dart';

final Logger _log = Logger('app.start');

/// Asks whether Android may stop holding the app back to save battery.
///
/// The right moment is when the agents have become reachable and the user is
/// done with what led there: the phone was set up, or a messenger connected.
/// Whoever says no is asked again only after Android has really ended the
/// agents, and not within [pause].
final class StayOn {
  StayOn(this._core, {required this._now});

  static const Duration pause = Duration(days: 14);

  /// When the user was asked, in milliseconds. Null when they were not, or may
  /// be asked again.
  static Preference<String?> askedIn(Preferences preferences) =>
      preferences.text('boot.askedToStayOn');

  /// The agents were gone because Android wanted it so.
  static void wasEnded(Preferences preferences, DateTime now) {
    final asked = askedIn(preferences);
    final at = int.tryParse(asked.value ?? '');
    if (at == null) return;
    final since = now.difference(DateTime.fromMillisecondsSinceEpoch(at));
    if (since >= pause) asked.value = null;
  }

  final AppCore _core;
  final DateTime Function() _now;
  final List<StreamSubscription<Object?>> _listening = [];
  bool _isAsking = false;
  bool _isClosed = false;

  void start() {
    for (final live in [
      _core.host.isServed,
      _core.works.isVisible,
      _core.lock.state,
    ]) {
      _listening.add(live.changes.listen((_) => look()));
    }
    _core.navigator.addListener(look);
    look();
  }

  bool get _isRightMoment {
    final preferences = _core.preferences;
    return askedIn(preferences).value == null &&
        preferences.isWelcomed.value &&
        _core.works.isVisible.value &&
        _core.lock.isOpen &&
        _core.phone.state.value is PhoneReady &&
        // Nobody is in the middle of something.
        _core.navigator.place.covers.isEmpty &&
        const {
          Availability.always,
          Availability.whileCharging,
        }.contains(_core.host.availability);
  }

  /// Call it when there is a window, too.
  void look() {
    if (!_isAsking && _isRightMoment) unawaited(_ask());
  }

  Future<void> _ask() async {
    _isAsking = true;
    try {
      final isFree = await _core.parts.outside.isFreeInBackground();
      if (isFree != false || _isClosed || !_isRightMoment) return;
      final context = _core.navigator.state?.context;
      if (context == null || !context.mounted) return;
      askedIn(_core.preferences).value = '${_now().millisecondsSinceEpoch}';
      final words = _core.host.words;
      final wants = await showFcConfirm(
        context,
        title: words.bootStayOnTitle,
        message: words.bootStayOnText,
        confirm: words.bootStayOnNext,
        cancel: words.bootStayOnLater,
      );
      if (wants) await _core.parts.outside.askForBackground();
    } on Trouble catch (trouble) {
      _log.info('No page for it: ${trouble.kind.name}');
    } finally {
      _isAsking = false;
    }
  }

  Future<void> close() async {
    _isClosed = true;
    _core.navigator.removeListener(look);
    for (final subscription in _listening) {
      await subscription.cancel();
    }
  }
}
