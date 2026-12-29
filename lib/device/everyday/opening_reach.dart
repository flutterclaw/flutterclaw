import 'package:fc_native/fc_native.dart' show NativeException, NativeScreen;
import 'package:logging/logging.dart';

final _log = Logger('phone.opening');

/// Whether an app, a page or an address can be opened now.
///
/// Both systems drop what an app opens from the background. Android makes an
/// exception for one that may operate others or show itself above them, so an
/// agent that is asked from elsewhere can open something there too.
final class OpeningReach {
  OpeningReach(
    this._screen, {
    required this.isOnScreen,
    required this._onChange,
  });

  final NativeScreen _screen;

  /// Whether the user has the app in front of them.
  final bool Function() isOnScreen;
  final void Function() _onChange;

  /// Whether the user has allowed it at any time, as far as is known.
  bool get isAnywhere => _isAnywhere;
  bool _isAnywhere = false;

  bool get isOpen => _isAnywhere || isOnScreen();

  /// Asks the system again. The user can have come back from its settings.
  Future<void> refresh() async {
    try {
      final isAnywhere = await _screen.opensFromAnywhere();
      if (isAnywhere == _isAnywhere) return;
      _isAnywhere = isAnywhere;
      _onChange();
    } on NativeException catch (error) {
      _log.warning('opening from anywhere: ${error.code.name}');
    }
  }
}
