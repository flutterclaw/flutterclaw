import 'package:fc_phone/fc_phone.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// The first code of [capture] that holds a text, or null.
ScannedCode? scannedCode(BarcodeCapture capture) {
  for (final barcode in capture.barcodes) {
    final text = barcode.rawValue;
    if (text == null || text.isEmpty) continue;
    final format = barcode.format;
    return ScannedCode(
      text,
      format: switch (format) {
        BarcodeFormat.unknown || BarcodeFormat.all => null,
        BarcodeFormat.qrCode => 'qr',
        _ => format.name.toLowerCase(),
      },
    );
  }
  return null;
}
