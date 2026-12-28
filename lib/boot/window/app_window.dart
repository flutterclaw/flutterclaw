import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/app.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/state/live_watch.dart';
import '../../app/state/preferences.dart';
import '../../words/design_words.dart';
import '../../words/words.dart';
import '../core/app_core.dart';
import 'lock_cover.dart';

/// How far the app is.
sealed class Opening {
  const Opening();
}

final class OpeningGoesOn extends Opening {
  const OpeningGoesOn();
}

final class Opened extends Opening {
  const Opened(this.core);

  final AppCore core;
}

/// Not even its own files can be read.
final class OpeningFailed extends Opening {
  const OpeningFailed();
}

/// The window of the app. The background is there with the first frame, and the
/// pages a moment later.
class AppWindow extends StatelessWidget {
  const AppWindow({
    required this.opening,
    required this.preferences,
    required this.onRetry,
    super.key,
  });

  final Live<Opening> opening;
  final Preferences preferences;
  final VoidCallback onRetry;

  Brightness _brightnessIn(BuildContext context) =>
      switch (preferences.appearance.value) {
        FcAppearance.light => Brightness.light,
        FcAppearance.dark => Brightness.dark,
        FcAppearance.system => MediaQuery.platformBrightnessOf(context),
      };

  @override
  Widget build(BuildContext context) => LiveHost(
    child: Builder(
      builder: (context) => switch (opening.watch(context)) {
        Opened(:final core) => FlutterClawApp(
          services: core.services,
          navigator: core.navigator,
          container: core.container,
          wrap: (context, child) => LockCover(
            lock: core.lock,
            child: core.parts.wrap(context, child),
          ),
        ),
        OpeningGoesOn() => ColoredBox(
          color: FcColors.ios(brightness: _brightnessIn(context)).page,
        ),
        OpeningFailed() => _Stuck(preferences: preferences, onRetry: onRetry),
      },
    ),
  );
}

/// A page of its own, because nothing of the app is there.
class _Stuck extends StatefulWidget {
  const _Stuck({required this.preferences, required this.onRetry});

  final Preferences preferences;
  final VoidCallback onRetry;

  @override
  State<_Stuck> createState() => _StuckState();
}

class _StuckState extends State<_Stuck> {
  late final RouterConfig<Object> _router = RouterConfig(
    routerDelegate: AppNavigator(
      home: _page,
      buildCover: (_, _, _) => const SizedBox.shrink(),
    ),
  );

  Widget _page(BuildContext context) {
    final words = context.words;
    return FcPage(
      title: '',
      child: FcEmpty(
        icon: FcIcon.warning,
        title: words.bootStuckTitle,
        text: words.bootStuckText,
        action: words.appTryAgain,
        onAction: widget.onRetry,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FcApp(
    routerConfig: _router,
    title: 'FlutterClaw',
    appearance: widget.preferences.appearance.watch(context),
    wallpaperColors: widget.preferences.wallpaperColors.watch(context),
    locale: widget.preferences.language.watch(context),
    localizationsDelegates: AppLanguages.delegates,
    localeOf: AppLanguages.shown,
    supportedLocales: AppLanguages.all,
    builder: (context, child) =>
        FcStringsScope(strings: designStrings(context.words), child: child!),
  );
}
