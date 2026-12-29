import 'package:fc_phone/fc_phone.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// The codes in the picture at [path], which the system reads.
Future<List<ScannedCode>> analyzePicture(String path) async {
  final controller = MobileScannerController(autoStart: false);
  try {
    final capture = await controller.analyzeImage(path);
    return capture == null ? const [] : scannedCodes(capture);
  } on MobileScannerBarcodeException {
    throw const PhoneFailed('This file cannot be read as a picture.');
  } on UnsupportedError {
    throw const PhoneUnavailable(
      Obstacle.unsupported,
      'This phone cannot read codes in pictures.',
    );
  } finally {
    await controller.dispose();
  }
}

/// The codes of [capture] that hold a text, each once.
List<ScannedCode> scannedCodes(BarcodeCapture capture) {
  final codes = <String, ScannedCode>{};
  for (final barcode in capture.barcodes) {
    final text = barcode.rawValue;
    if (text == null || text.isEmpty) continue;
    final format = barcode.format;
    codes[text] ??= ScannedCode(
      text,
      format: switch (format) {
        BarcodeFormat.unknown || BarcodeFormat.all => null,
        BarcodeFormat.qrCode => 'qr',
        _ => format.name.toLowerCase(),
      },
    );
  }
  return codes.values.toList();
}
