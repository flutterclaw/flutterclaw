import 'dart:typed_data';

import 'package:fc_phone/fc_phone.dart' show PageDress, WebCookie;
import 'package:flutter/widgets.dart';

/// The browser of the system, as thin as it gets. What may be opened, what a
/// page is told and what the agent hears of it is decided above it.
abstract interface class WebEngine {
  /// Sends everything that pages load through [proxy] from now on, also the
  /// pages that are open already. Without a [proxy] nothing is loaded at all.
  ///
  /// Throws a `PhoneUnavailable` where that is not possible.
  Future<void> route(Uri? proxy);

  /// Opens an empty page and completes when it is ready to load something.
  /// Where [route] can do nothing, the page is kept away from everything at home
  /// but [homeHosts], see `WebViews.open`.
  Future<EnginePage> open(
    PageListener listener,
    Set<String> homeHosts,
    PageDress dress,
  );

  /// Deletes cookies, storage and the cache of all pages.
  Future<void> clear();
}

abstract interface class EnginePage {
  Future<void> load(Uri address);

  Future<void> stop();

  /// False when there is nothing before this page.
  Future<bool> back();

  /// False when there is nothing after this page.
  Future<bool> forward();

  /// What it says to sites that it is.
  String get userAgent;

  /// Runs the body of an async function and returns JSON. Throws a
  /// [ScriptFailed] when it throws, or when the document went away meanwhile.
  ///
  /// With [isOfPage] it is a script of the page itself. Nobody waits for it any
  /// more when [isWanted] says so.
  Future<Object?> run(
    String body,
    Map<String, Object?> arguments, {
    bool isOfPage = false,
    bool Function()? isWanted,
  });

  /// Runs [scripts] in every document from now on, and no others of ours but
  /// those that keep it from doing harm.
  Future<void> startWith(List<String> scripts);

  EngineCookies get cookies;

  /// The visible part as a JPEG, [width] pixels wide. Null when the system does
  /// not give one.
  Future<Uint8List?> picture(int width);

  /// In CSS pixels.
  Future<Size?> size();

  /// Without effect while the user sees the page.
  Future<void> resize(Size size);

  /// The page for the user, who touches it. Only once at a time. [onGone] is
  /// called when it is off the screen again and the agent can go on.
  Widget view({required VoidCallback onGone});

  Future<void> close();
}

/// What sites leave in the browser, for the address of a page.
abstract interface class EngineCookies {
  Future<List<WebCookie>> of(Uri page);

  /// False when the system does not take it.
  Future<bool> set(Uri page, WebCookie cookie);

  Future<void> delete(Uri page, WebCookie cookie);
}

/// Hears what a page does. Every answer is the one a stranger gets.
abstract interface class PageListener {
  /// Whether the page, or a frame in it, may go to [address].
  Future<bool> mayOpen(Uri address, {required bool isMainFrame});

  /// Whether something may be loaded from [address]. Asked on Android only.
  Future<bool> mayLoad(Uri address, {required bool isMainFrame});

  /// Another document is on its way.
  void onStarted();

  /// Where the document that is there now comes from, by its own word. What the
  /// systems call the address of a view can be that of a page that is still on
  /// its way, while a stranger's is shown.
  void onMoved(Uri address);

  void onFinished();

  /// The page itself could not be loaded. [reason] comes from the system.
  void onFailed(String reason);

  void onTitle(String title);

  /// The page asks something and waits. True when the user is there and the
  /// system may show the question; otherwise the answer is Cancel.
  bool onDialog(String text);

  /// Whether the user may choose files for the page now.
  bool onFileChooser();

  void onDownload(Uri? address, String name);

  /// The page asks for a window, and [onWindow] follows when it is known where
  /// that goes.
  void onWindowAsked();

  /// True when the user sees the page: it opens [address] in place of a window.
  bool onWindow(Uri? address);

  /// The system ended the page. It can only be closed.
  void onCrashed();
}

/// [message] can hold text of the page.
final class ScriptFailed implements Exception {
  const ScriptFailed(this.message);

  final String message;

  @override
  String toString() => 'ScriptFailed: $message';
}
