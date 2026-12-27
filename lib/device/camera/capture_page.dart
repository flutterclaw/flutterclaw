import 'package:fc_core/fc_core.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../words/words.dart';
import 'capture_show.dart';
import 'scan_formats.dart';

const _black = Color(0xFF000000);
const _white = Color(0xFFFFFFFF);

/// The whole window while the camera is in use: who uses it, what it sees and
/// a way to stop it.
class CapturePage extends StatelessWidget {
  const CapturePage({required this.show, super.key});

  final CaptureShow show;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: _black,
    child: SafeArea(
      child: ListenableBuilder(
        listenable: show,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Title(_title(context.words)),
            Expanded(child: _view(context)),
            _Foot(show: show),
          ],
        ),
      ),
    ),
  );

  String _title(Words words) {
    final agent = revealed(show.askedBy ?? '').trim();
    return switch (show.kind) {
      CaptureKind.picture => words.cameraTakingPicture(agent),
      CaptureKind.video => words.cameraFilming(agent),
      CaptureKind.videoWithSound => words.cameraFilmingSound(agent),
      CaptureKind.scan => words.cameraScanTitle,
    };
  }

  Widget _view(BuildContext context) {
    if (show.kind == CaptureKind.scan) {
      return MobileScanner(
        onDetect: (capture) {
          final code = scannedCode(capture);
          if (code != null) show.finishScan(code);
        },
        errorBuilder: (context, error) =>
            _Title(context.words.cameraNotAvailable),
        placeholderBuilder: (context) =>
            const Center(child: FcSpinner(color: _white)),
      );
    }
    return Center(
      child: show.preview ?? const FcSpinner(color: _white, size: 32),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(FcSpace.x4),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: context.type.headline.copyWith(color: _white),
    ),
  );
}

class _Foot extends StatelessWidget {
  const _Foot({required this.show});

  final CaptureShow show;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final isScan = show.kind == CaptureKind.scan;
    return Padding(
      padding: const EdgeInsets.all(FcSpace.x4),
      child: Column(
        spacing: FcSpace.x3,
        children: [
          if (!isScan)
            Semantics(
              liveRegion: true,
              child: Text(switch (show.phase) {
                CapturePhase.opening => words.cameraOpening,
                CapturePhase.countdown => words.cameraCountdown(show.seconds),
                CapturePhase.recording => words.cameraRecording(show.seconds),
                CapturePhase.saving => words.cameraSaving,
              }, style: context.type.title.copyWith(color: _white)),
            ),
          FcButton(
            label: isScan ? words.cameraClose : words.cameraStop,
            size: FcButtonSize.large,
            destructive: !isScan,
            expand: true,
            onPressed: show.onStop,
          ),
        ],
      ),
    );
  }
}
