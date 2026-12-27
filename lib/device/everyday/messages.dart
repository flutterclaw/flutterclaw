import 'package:fc_native/fc_native.dart' show NativeDevice;
import 'package:fc_phone/fc_phone.dart';

import '../outside/links.dart';
import '../permissions/guard.dart';
import 'on_screen.dart';

/// Fills in a message for the apps of the system. Nothing is sent from here.
final class PhoneMessages implements Messages {
  const PhoneMessages(
    this._native, {
    required this._isOnScreen,
    this._open = openWithSystem,
  });

  final NativeDevice _native;
  final bool Function() _isOnScreen;
  final OpenAddress _open;

  @override
  Future<void> writeText(List<String> recipients, String text) =>
      guard('write a text message', () {
        requireScreen(_isOnScreen(), 'write a text message');
        return _native.composeMessage([
          for (final recipient in recipients) _number(recipient),
        ], text);
      });

  @override
  Future<void> writeEmail({
    required List<String> to,
    String subject = '',
    String body = '',
  }) => guard('write an e-mail', () async {
    requireScreen(_isOnScreen(), 'write an e-mail');
    if (await _open(emailAddress(to: to, subject: subject, body: body))) return;
    throw const PhoneUnavailable(
      Obstacle.unsupported,
      'There is no app for e-mail on this phone.',
    );
  });

  @override
  Future<void> call(String number) => guard('call', () {
    requireScreen(_isOnScreen(), 'call');
    return _native.dial(_number(number));
  });

  /// With several numbers in one, a message would go to somebody the user was
  /// not told of.
  static String _number(String text) {
    final number = text.trim();
    if (RegExp(r'^\+?[\d\s()./*#-]{2,40}$').hasMatch(number) &&
        number.contains(RegExp(r'\d'))) {
      return number.replaceAll(RegExp('[^0-9+*#]'), '');
    }
    throw const PhoneFailed('That is not a phone number.');
  }
}

/// A `mailto:` address in which nothing can add a recipient of its own.
Uri emailAddress({
  required List<String> to,
  String subject = '',
  String body = '',
}) {
  for (final address in to) {
    if (!RegExp(r'^[^\s@,;<>"]+@[^\s@,;<>"]+$').hasMatch(address.trim())) {
      throw const PhoneFailed('That is not an e-mail address.');
    }
  }
  final query = [
    if (subject.isNotEmpty) 'subject=${Uri.encodeComponent(subject)}',
    // RFC 6068 wants both characters at the end of a line.
    if (body.isNotEmpty)
      'body=${Uri.encodeComponent(body.replaceAll(RegExp(r'\r?\n'), '\r\n'))}',
  ].join('&');
  final path = [for (final address in to) Uri.encodeComponent(address.trim())]
      .join(',');
  return Uri.parse('mailto:$path${query.isEmpty ? '' : '?$query'}');
}
