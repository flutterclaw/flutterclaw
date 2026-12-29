import 'dart:collection';

import 'package:fc_phone/fc_phone.dart' show PageLoads;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'content_rules.dart';
import 'page_blocking.dart';
import 'page_scripts.dart';
import 'page_world_runner.dart';

/// Out of reach of the page. Android has no such thing, see [PageWorldRunner].
final ContentWorld ourWorld = ContentWorld.world(name: 'fc');

/// A page that can do as little as possible. [isRouted] is false where there is
/// no proxy, and rules keep it away from the network at home instead, except
/// from [homeHosts]. They count until the page is closed.
InAppWebViewSettings pageSettings({
  required bool isAndroid,
  required bool isRouted,
  required Set<String> homeHosts,
  required String userAgent,
  Set<PageLoads> blocked = const {},
}) => InAppWebViewSettings(
  userAgent: userAgent,
  // Android tells every site the name of the app otherwise.
  requestedWithHeaderOriginAllowList: isAndroid ? const {} : null,
  // The bridge of the plugin would be an object in every page.
  javaScriptBridgeEnabled: false,
  useShouldOverrideUrlLoading: true,
  useOnDownloadStart: true,
  useShouldInterceptRequest: isAndroid,
  useOnRenderProcessGone: isAndroid,
  useOnShowFileChooser: isAndroid,
  // A tap of ours is none for the system. Each window is asked about.
  supportMultipleWindows: true,
  javaScriptCanOpenWindowsAutomatically: true,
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
  contentBlockers: isAndroid
      ? const []
      : [
          if (!isRouted) ...[
            for (final filter in homeAddressFilters)
              _rule(filter, ContentBlockerActionType.BLOCK),
            for (final filter in filtersOfAllowed(homeHosts))
              _rule(filter, ContentBlockerActionType.IGNORE_PREVIOUS_RULES),
          ],
          // Last, because the rules above would undo them.
          ...blockersOf(blocked),
        ],
);

ContentBlocker _rule(String filter, ContentBlockerActionType type) =>
    ContentBlocker(
      trigger: ContentBlockerTrigger(urlFilter: filter),
      action: ContentBlockerAction(type: type),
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
