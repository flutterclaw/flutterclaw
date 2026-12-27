import 'dart:collection';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'content_rules.dart';
import 'page_scripts.dart';
import 'page_world_runner.dart';

/// Out of reach of the page. Android has no such thing, see [PageWorldRunner].
final ContentWorld ourWorld = ContentWorld.world(name: 'fc');

/// A page that can do as little as possible. [isRouted] is false where there is
/// no proxy, and rules keep it away from the network at home instead.
InAppWebViewSettings pageSettings({
  required bool isAndroid,
  required bool isRouted,
}) => InAppWebViewSettings(
  // The bridge of the plugin would be an object in every page.
  javaScriptBridgeEnabled: false,
  useShouldOverrideUrlLoading: true,
  useOnDownloadStart: true,
  useShouldInterceptRequest: isAndroid,
  useOnRenderProcessGone: isAndroid,
  useOnShowFileChooser: isAndroid,
  supportMultipleWindows: true,
  mediaPlaybackRequiresUserGesture: true,
  allowsInlineMediaPlayback: true,
  allowsAirPlayForMediaPlayback: false,
  allowsPictureInPictureMediaPlayback: false,
  allowsLinkPreview: false,
  allowFileAccess: false,
  allowContentAccess: false,
  allowFileAccessFromFileURLs: false,
  allowUniversalAccessFromFileURLs: false,
  geolocationEnabled: false,
  enterpriseAuthenticationAppLinkPolicyEnabled: false,
  needInitialFocus: false,
  isInspectable: false,
  contentBlockers: isAndroid || isRouted
      ? const []
      : [
          for (final filter in homeAddressFilters)
            ContentBlocker(
              trigger: ContentBlockerTrigger(urlFilter: filter),
              action: ContentBlockerAction(
                type: ContentBlockerActionType.BLOCK,
              ),
            ),
        ],
);

/// What runs in every document before its own scripts.
UnmodifiableListView<UserScript> pageUserScripts({required bool isAndroid}) =>
    UnmodifiableListView([
      UserScript(
        source: guardScript,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
        contentWorld: ContentWorld.PAGE,
      ),
      if (!isAndroid)
        UserScript(
          source: filePickerScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
          contentWorld: ourWorld,
        ),
    ]);
