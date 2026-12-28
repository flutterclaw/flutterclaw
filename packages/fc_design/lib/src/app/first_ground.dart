import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../foundation/colors.dart';
import 'app.dart';
import 'first_frame.dart';
import 'native/system_settings.dart';
import 'wallpaper_scheme.dart';

/// The window while there is no app yet, in the color that the pages of [FcApp]
/// will have: the same ground from the launch screen to the first page.
class FcFirstGround extends StatefulWidget {
  const FcFirstGround({
    this.appearance = FcAppearance.system,
    this.wallpaperColors = true,
    super.key,
  });

  final FcAppearance appearance;

  /// Like [FcApp.wallpaperColors].
  final bool wallpaperColors;

  @override
  State<FcFirstGround> createState() => _FcFirstGroundState();
}

class _FcFirstGroundState extends State<FcFirstGround> {
  FirstFrame? _first;

  @override
  void initState() {
    super.initState();
    if (defaultTargetPlatform != TargetPlatform.android) return;
    _first = FirstFrame.after(
      SystemSettingsReader.readAhead().whenComplete(() {
        if (mounted) setState(() {});
      }),
    );
  }

  @override
  void dispose() {
    _first?.show();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MediaQuery.fromView(
    view: View.of(context),
    child: Builder(
      builder: (context) {
        final brightness = widget.appearance.brightnessIn(context);
        final colors = defaultTargetPlatform == TargetPlatform.android
            ? FcColors.material(
                fcAndroidScheme(
                  widget.wallpaperColors
                      ? SystemSettingsReader.last.wallpaper
                      : const {},
                  brightness,
                ),
              )
            : FcColors.ios(brightness: brightness);
        return ColoredBox(color: colors.page);
      },
    ),
  );
}
