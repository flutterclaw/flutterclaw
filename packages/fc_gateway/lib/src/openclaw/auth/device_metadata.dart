import '../../auth/client_record.dart';
import '../wire/connect_params.dart';

/// Apps for phones, tablets and watches.
bool isMobileApp(ClientInfo client) => const {
  'openclaw-android',
  'openclaw-ios',
  'openclaw-watchos',
}.contains(client.id);

/// Whether a client is one of the apps a setup code is made for. This keeps
/// out nobody who lies; it only avoids that a code ends up in the wrong
/// program.
bool isOfficialMobileApp(ClientInfo client) {
  final platform = _plain(client.platform);
  final family = _plain(client.deviceFamily);
  return switch (client.id) {
    'openclaw-android' => _isAndroid.hasMatch(platform) && family == 'android',
    'openclaw-ios' =>
      _isIos.hasMatch(platform) &&
          const {'iphone', 'ipad', 'ios'}.contains(family),
    _ => false,
  };
}

/// Whether a device is still what it was when the owner approved it. An update
/// of the operating system does not count as a change.
bool isSameDevice(DeviceFacts known, ClientInfo client) {
  final wasFamily = _plain(known.family);
  if (wasFamily.isNotEmpty && wasFamily != _plain(client.deviceFamily)) {
    return false;
  }
  final was = _plain(known.platform);
  final now = _plain(client.platform);
  if (was.isEmpty || was == now) return true;
  final kind = _systemOf(was);
  return kind != null && kind == _systemOf(now);
}

final RegExp _isIos = RegExp(r'^(?:ios|ipados)(?:\s|$)');
final RegExp _isAndroid = RegExp(r'^android(?:\s|$)');

String? _systemOf(String platform) {
  if (_isIos.hasMatch(platform)) return 'ios';
  if (_isAndroid.hasMatch(platform)) return 'android';
  if (platform.startsWith('watchos')) return 'watchos';
  // The runtime of the command line client says darwin, the app macOS.
  if (platform == 'darwin' || platform.startsWith('macos')) return 'macos';
  return null;
}

String _plain(String? text) => (text ?? '').trim().toLowerCase();
