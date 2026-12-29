import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../app/services/outside.dart' show ScannerObstacle;
import '../error_kind.dart';

final Logger _log = Logger('app.device.scanner');

/// The camera of the scanner. One is made for every [CodeScanner].
abstract interface class ScanCamera {
  /// The texts of the codes in the picture, again and again while they are in it.
  Stream<List<String>> get codes;

  /// Completes when it runs. Null then, and otherwise why it does not.
  Future<ScannerObstacle?> start();
  Future<void> stop();
  Future<void> close();

  /// What it sees. Black until it runs.
  Widget view();
}

/// Reads codes while it is on the screen and the app is in front.
class CodeScanner extends StatefulWidget {
  const CodeScanner({
    required this.onCode,
    required this.onObstacle,
    this.createCamera = PluginScanCamera.new,
    super.key,
  });

  final ValueChanged<String> onCode;
  final ValueChanged<ScannerObstacle> onObstacle;
  final ScanCamera Function() createCamera;

  @override
  State<CodeScanner> createState() => _CodeScannerState();
}

class _CodeScannerState extends State<CodeScanner> {
  late final ScanCamera _camera = widget.createCamera();
  late final StreamSubscription<List<String>> _codes;
  late final AppLifecycleListener _lifecycle;
  final Set<String> _reported = {};

  /// Starting and stopping take time, and the user can be faster.
  Future<void> _turn = Future.value();
  bool _isWanted = true;

  @override
  void initState() {
    super.initState();
    _codes = _camera.codes.listen(_onCodes);
    _lifecycle = AppLifecycleListener(
      onResume: () => _want(isWanted: true),
      // Not when it is only inactive, as while the system asks for the camera.
      onHide: () => _want(isWanted: false),
    );
    _want(isWanted: true);
  }

  void _want({required bool isWanted}) {
    _isWanted = isWanted;
    _turn = _turn.then((_) => _follow());
  }

  Future<void> _follow() async {
    if (!mounted) return;
    try {
      if (!_isWanted) return await _camera.stop();
      final obstacle = await _camera.start();
      if (obstacle != null && mounted && _isWanted) widget.onObstacle(obstacle);
    } on Exception catch (error) {
      _log.warning('The camera failed: ${kindOf(error)}');
      if (mounted && _isWanted) widget.onObstacle(ScannerObstacle.noCamera);
    }
  }

  void _onCodes(List<String> codes) {
    for (final code in codes) {
      if (!mounted) return;
      if (code.isNotEmpty && _reported.add(code)) widget.onCode(code);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_codes.cancel());
    unawaited(_turn.then((_) => _close()));
    super.dispose();
  }

  Future<void> _close() async {
    try {
      await _camera.close();
    } on Exception catch (error) {
      _log.warning('The camera did not close: ${kindOf(error)}');
    }
  }

  @override
  Widget build(BuildContext context) => _camera.view();
}

/// mobile_scanner.
final class PluginScanCamera implements ScanCamera {
  PluginScanCamera()
    : _controller = MobileScannerController(
        autoStart: false,
        formats: const [BarcodeFormat.qrCode],
      );

  final MobileScannerController _controller;

  @override
  Stream<List<String>> get codes => _controller.barcodes.map(
    (capture) => [for (final code in capture.barcodes) ?code.rawValue],
  );

  @override
  Future<ScannerObstacle?> start() async {
    await _controller.start();
    if (_controller.value.isRunning) return null;
    return switch (_controller.value.error?.errorCode) {
      null => null,
      MobileScannerErrorCode.permissionDenied => ScannerObstacle.notAllowed,
      _ => ScannerObstacle.noCamera,
    };
  }

  @override
  Future<void> stop() => _controller.stop();

  @override
  Future<void> close() => _controller.dispose();

  static const Widget _black = ColoredBox(color: Color(0xFF000000));

  @override
  Widget view() => MobileScanner(
    controller: _controller,
    placeholderBuilder: (_) => _black,
    errorBuilder: (_, _) => _black,
  );
}
