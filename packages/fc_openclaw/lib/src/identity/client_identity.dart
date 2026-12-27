import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

/// What this app calls itself towards a gateway.
///
/// The gateway knows a closed list of client ids and pairs a phone from a setup
/// code only when id, platform and device family are those of the official
/// apps. It also pins platform and family at pairing time, so changing either
/// string later forces the user to approve the phone again. "FlutterClaw"
/// therefore appears only in the texts people read.
@immutable
final class ClientIdentity {
  ClientIdentity._({
    required this.id,
    required this.version,
    required this.platform,
    required this.deviceFamily,
    required this.displayName,
    required this.userAgent,
    String? modelIdentifier,
    String? instanceId,
    String? locale,
    String? timeZone,
  }) : modelIdentifier = _known(modelIdentifier),
       instanceId = _known(instanceId),
       locale = _known(locale),
       timeZone = _known(timeZone);

  /// An Android phone or tablet. [deviceName] is what the user calls it.
  factory ClientIdentity.android({
    required String appVersion,
    required String deviceName,
    String? osVersion,
    String? modelIdentifier,
    String? instanceId,
    String? locale,
    String? timeZone,
  }) => ClientIdentity._(
    id: 'openclaw-android',
    version: appVersion,
    // A version suffix such as "Android 8.1.0" is not recognised by the
    // gateway's platform table; the bare word always is.
    platform: 'android',
    deviceFamily: 'Android',
    displayName: _displayName(deviceName),
    userAgent: _userAgent(
      appVersion,
      osVersion == null ? 'Android' : 'Android $osVersion',
    ),
    modelIdentifier: modelIdentifier,
    instanceId: instanceId,
    locale: locale,
    timeZone: timeZone,
  );

  /// An iPhone, or an iPad when [isPad]. [osVersion] is `major.minor.patch`;
  /// missing parts are filled with zero.
  factory ClientIdentity.ios({
    required String appVersion,
    required String deviceName,
    required String osVersion,
    bool isPad = false,
    String? modelIdentifier,
    String? instanceId,
    String? locale,
    String? timeZone,
  }) {
    final platform = '${isPad ? 'iPadOS' : 'iOS'} ${_threeParts(osVersion)}';
    return ClientIdentity._(
      id: 'openclaw-ios',
      version: appVersion,
      platform: platform,
      deviceFamily: isPad ? 'iPad' : 'iPhone',
      displayName: _displayName(deviceName),
      userAgent: _userAgent(appVersion, platform),
      modelIdentifier: modelIdentifier,
      instanceId: instanceId,
      locale: locale,
      timeZone: timeZone,
    );
  }

  final String id;
  final String version;
  final String platform;
  final String deviceFamily;
  final String displayName;
  final String userAgent;
  final String? modelIdentifier;

  /// Stable per installation. The gateway uses it to merge presence entries.
  final String? instanceId;

  /// BCP 47 tag.
  final String? locale;

  /// IANA name.
  final String? timeZone;

  /// The `client` member of the connect request; [mode] is `ui` or `node`.
  JsonMap toJson({required String mode}) => withoutNulls({
    'id': id,
    'displayName': displayName,
    'version': version,
    'platform': platform,
    'deviceFamily': deviceFamily,
    'modelIdentifier': modelIdentifier,
    'mode': mode,
    'instanceId': instanceId,
    'timeZone': timeZone,
  });

  /// What the system reports as blank is left out: the gateway refuses empty
  /// strings, and with them the connection.
  static String? _known(String? value) {
    final text = value?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static String _displayName(String deviceName) {
    final name = deviceName.trim();
    return name.isEmpty ? 'FlutterClaw' : '$name (FlutterClaw)';
  }

  static String _userAgent(String appVersion, String os) =>
      'FlutterClaw/$appVersion ($os)';

  static String _threeParts(String version) {
    final numbers = RegExp(r'\d+')
        .allMatches(version)
        .map((m) => m[0]!)
        .take(3)
        .toList();
    while (numbers.length < 3) {
      numbers.add('0');
    }
    return numbers.join('.');
  }
}
