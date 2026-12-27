import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens an address in the app made for it. False when there is none.
typedef OpenAddress = Future<bool> Function(Uri address);

/// With url_launcher. Pages open in the browser, not in a sheet of ours.
Future<bool> openWithSystem(Uri address) async {
  try {
    return await launchUrl(address, mode: LaunchMode.externalApplication);
  } on PlatformException catch (error) {
    // Android says it so, iOS answers false.
    if (error.code == 'ACTIVITY_NOT_FOUND') return false;
    rethrow;
  }
}
