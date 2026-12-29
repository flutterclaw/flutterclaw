import '../phone_tool.dart';

/// Schemes that can read files of the phone, run code, reach into other apps
/// with more than a link, or install something.
const Set<String> _harmful = {
  'about',
  'android-app',
  'android.resource',
  'blob',
  'chrome',
  'content',
  'data',
  'file',
  'flutterclaw',
  'intent',
  'itms-services',
  'jar',
  'javascript',
  'oc-pair',
  'package',
  'vbscript',
  'view-source',
};

/// Schemes that have an action of their own, which asks for approval in words
/// of its own.
const Map<String, String> _elsewhere = {
  'tel': 'the compose tool',
  'telprompt': 'the compose tool',
  'facetime': 'the compose tool',
  'facetime-audio': 'the compose tool',
  'sms': 'the compose tool',
  'smsto': 'the compose tool',
  'mms': 'the compose tool',
  'mmsto': 'the compose tool',
  'mailto': 'the compose tool',
  'shortcuts': 'the run_shortcut tool',
  'workflow': 'the run_shortcut tool',
  'app-settings': 'the settings action',
  'app-prefs': 'the settings action',
  'prefs': 'the settings action',
  'settings': 'the settings action',
};

/// Schemes that an app must not get from an agent in an intent either.
const Set<String> _neverSent = {
  'about', 'android-app', 'blob', 'data', 'file', 'flutterclaw', //
  'intent', 'jar', 'javascript', 'oc-pair', 'vbscript',
};

/// The address of an intent, which can also name an entry or a number. Throws a
/// [PhoneToolError] when it cannot be sent.
Uri intentAddress(String target) {
  final address = Uri.tryParse(target);
  if (address == null || !address.hasScheme || target.contains(_unseen)) {
    throw const PhoneToolError(
      '"target" must be an address such as https://example.org, geo:0,0?q=cafe '
      'or tel:123, without spaces.',
    );
  }
  final scheme = address.scheme.toLowerCase();
  if (_neverSent.contains(scheme)) {
    throw PhoneToolError('Addresses that start with $scheme: are not sent.');
  }
  if (scheme == 'tel' && Uri.decodeComponent(target).contains(RegExp('[*#]'))) {
    throw const PhoneToolError(
      'Codes with * or # are not dialed: they change the settings of a line.',
    );
  }
  return address;
}

final RegExp _unseen = RegExp(
  r'[\u0000-\u0020\u007f\u200b-\u200f\u202a-\u202e\ufeff]',
);

/// The address [target] stands for, if it is safe to open. Throws a
/// [PhoneToolError] otherwise.
Uri webAddress(String target) {
  if (target.contains(_unseen)) {
    throw const PhoneToolError(
      'An address cannot contain spaces or control characters.',
    );
  }
  var text = target;
  // "example.org/page" is a web address without its beginning.
  if (RegExp(r'^[\w-]+(\.[\w-]+)+(:\d{1,5})?([/?#].*)?$').hasMatch(text)) {
    text = 'https://$text';
  }
  final address = Uri.tryParse(text);
  if (address == null || !address.hasScheme) {
    throw const PhoneToolError('That is not a web address.');
  }
  final scheme = address.scheme.toLowerCase();
  if (_harmful.contains(scheme)) {
    throw PhoneToolError('Addresses that start with $scheme: are not opened.');
  }
  if (_elsewhere[scheme] case final tool?) {
    throw PhoneToolError('For $scheme: addresses use $tool.');
  }
  if (scheme == 'http' || scheme == 'https') {
    if (address.host.isEmpty) {
      throw const PhoneToolError('That is not a web address.');
    }
    if (address.userInfo.isNotEmpty) {
      // "https://bank.example@evil.example" looks like the bank.
      throw const PhoneToolError(
        'Web addresses with a name before an @ are not opened.',
      );
    }
  }
  return address;
}
