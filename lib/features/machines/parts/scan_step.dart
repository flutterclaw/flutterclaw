import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/services/app_services.dart';
import '../../../app/services/outside.dart';
import '../../../words/words.dart';

/// The camera, which looks for the code on another screen.
class ScanStep extends ConsumerStatefulWidget {
  const ScanStep({required this.onCode, required this.onBack, super.key});

  final ValueChanged<String> onCode;
  final VoidCallback onBack;

  @override
  ConsumerState<ScanStep> createState() => _ScanStepState();
}

class _ScanStepState extends ConsumerState<ScanStep> {
  ScannerObstacle? _obstacle;
  bool _isRead = false;
  late final Widget _scanner = ref
      .read(outsideProvider)
      .scanner(onCode: _onCode, onObstacle: _onObstacle);

  void _onCode(String code) {
    if (_isRead || !mounted) return;
    _isRead = true;
    FcHaptics.finished();
    widget.onCode(code);
  }

  void _onObstacle(ScannerObstacle obstacle) {
    // The camera may say so while it is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _obstacle = obstacle);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final fc = context.fc;
    final margin = FcWidth.of(context).margin;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.onBack();
      },
      child: FcPage(
        title: words.machinesScan,
        grouped: true,
        maxWidth: FcSpace.form,
        leading: FcBarItem(
          id: 'back',
          label: words.appBack,
          icon: FcIcon.back,
          onPressed: widget.onBack,
        ),
        slivers: [
          if (_obstacle case final obstacle?)
            SliverFillRemaining(
              hasScrollBody: false,
              child: switch (obstacle) {
                ScannerObstacle.notAllowed => FcEmpty(
                  icon: FcIcon.camera,
                  title: words.machinesCameraOff,
                  text: words.machinesCameraOffWhy,
                  action: words.machinesOpenSettings,
                  onAction: ref.read(outsideProvider).openSystemSettings,
                ),
                ScannerObstacle.noCamera => FcEmpty(
                  icon: FcIcon.camera,
                  title: words.machinesNoCamera,
                  text: words.machinesNoCameraWhy,
                  action: words.machinesTypeInstead,
                  onAction: widget.onBack,
                ),
              },
            )
          else ...[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(margin, FcSpace.x4, margin, 0),
              sliver: SliverToBoxAdapter(
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Semantics(
                    label: words.machinesCamera,
                    child: ClipPath(
                      clipper: ShapeBorderClipper(
                        shape: fc.shape.rounded(fc.shape.composer),
                      ),
                      child: ColoredBox(color: fc.colors.fill, child: _scanner),
                    ),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                margin + FcSpace.x4,
                FcSpace.x6,
                margin + FcSpace.x4,
                FcSpace.x6,
              ),
              sliver: SliverToBoxAdapter(
                child: WholeWords(
                  words.machinesScanWhy,
                  textAlign: TextAlign.center,
                  style: fc.type.body.copyWith(color: fc.colors.textSecondary),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
