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

/// The address [target] stands for, if it is safe to open. Throws a
/// [PhoneToolError] otherwise.
Uri webAddress(String target) {
  if (RegExp(r'[\u0000-\u0020\u007f\u200b-\u200f\u202a-\u202e\ufeff]')
      .hasMatch(target)) {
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
