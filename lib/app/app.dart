import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderContainer, ProviderScope, UncontrolledProviderScope;

import '../features/talk/talk_frame.dart';
import '../words/design_words.dart';
import '../words/words.dart';
import 'navigation/app_navigator.dart';
import 'services/app_services.dart';
import 'services/web_pictures.dart';
import 'shell.dart';
import 'state/live_watch.dart';

/// Knows how to build every page. Created before the app, so that a tapped
/// notification can lead somewhere at once.
AppNavigator createNavigator([
  Place place = const Place(),
  Widget home = const AppShell(),
]) => AppNavigator(
  place: place,
  home: (context) => home,
  buildCover: (context, cover, index) => CoverView(cover: cover, index: index),
);

/// The whole app.
class FlutterClawApp extends StatefulWidget {
  const FlutterClawApp({
    required this.services,
    required this.navigator,
    this.languageOverride,
    this.wrap,
    this.container,
    super.key,
  });

  final AppServices services;
  final AppNavigator navigator;

  /// For pictures of the other platform.
  final DesignLanguage? languageOverride;

  /// Something around all pages: the camera, or whatever a test wants.
  final TransitionBuilder? wrap;

  /// With the overrides of [services], where something else than the pages needs
  /// what the providers know. It outlives this widget.
  final ProviderContainer? container;

  @override
  State<FlutterClawApp> createState() => _FlutterClawAppState();
}

class _FlutterClawAppState extends State<FlutterClawApp> {
  late final RouterConfig<Object> _router = RouterConfig(
    routerDelegate: widget.navigator,
    backButtonDispatcher: RootBackButtonDispatcher(),
  );

  @override
  Widget build(BuildContext context) {
    final app = _app();
    return switch (widget.container) {
      final container? => UncontrolledProviderScope(
        container: container,
        child: app,
      ),
      null => ProviderScope(overrides: widget.services.overrides, child: app),
    };
  }

  Widget _app() => LiveHost(
    child: Builder(
      builder: (context) {
        final preferences = widget.services.preferences;
        FcHaptics.enabled = preferences.haptics.watch(context);
        // The one place where the screens learn that the phone saves.
        final isSaving = widget.services.thisPhone.energy
            .watch(context)
            .isSaving;
        FcHaptics.onlyForTouches = isSaving;
        return FcApp(
          routerConfig: _router,
          title: 'FlutterClaw',
          appearance: preferences.appearance.watch(context),
          wallpaperColors: preferences.wallpaperColors.watch(context),
          reduceMotion: isSaving,
          reduceTransparency: isSaving,
          locale: preferences.language.watch(context),
          localizationsDelegates: AppLanguages.delegates,
          localeOf: AppLanguages.shown,
          supportedLocales: AppLanguages.all,
          languageOverride: widget.languageOverride,
          builder: (context, child) {
            // Behind the door of the app, as everything that is said.
            final framed = TalkFrame(
              navigator: widget.navigator,
              child: child!,
            );
            return FcStringsScope(
              strings: designStrings(context.words),
              child: FcChatStringsScope(
                strings: chatStrings(context.words),
                child: FcWebPictures(
                  imageOf: (address) =>
                      WebPictureImage(widget.services.webPictures, address),
                  child: widget.wrap?.call(context, framed) ?? framed,
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
