import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../foundation/theme.dart';
import 'layout.dart';
import 'native/native_chrome.dart';

/// A page that fills the whole window and has no bars: a voice conversation, the
/// camera, a picture.
///
/// Without this widget the bars of iOS keep their room above and below such a
/// page, because nobody has told them that it is not a dialog.
class FcBarePage extends StatefulWidget {
  const FcBarePage({required this.child, super.key});

  /// Keeps clear of the edges of the window with `MediaQuery.paddingOf`, and has
  /// a button to leave the page.
  final Widget child;

  @override
  State<FcBarePage> createState() => _FcBarePageState();
}

class _FcBarePageState extends State<FcBarePage> {
  NativeChrome? _chrome;
  ChromePageClaim? _claim;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = context.fc.language == DesignLanguage.glass
        ? NativeChromeScope.maybeOf(context)
        : null;
    if (chrome != _chrome) {
      _claim?.release();
      _chrome = chrome;
      _claim = chrome?.claimPage();
    }
    if (FcActiveScope.of(context)) {
      _claim?.updateBare();
    } else {
      _claim?.update(null);
    }
  }

  @override
  void dispose() {
    _claim?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => context.fc.isApple
      ? widget.child
      // Fields, chips and ink of Android need one above them.
      : Material(type: MaterialType.transparency, child: widget.child);
}
