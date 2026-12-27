import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'pictures.dart';

/// Web pages without a window.
abstract interface class WebViews {
  /// Opens an empty page.
  ///
  /// It shares cookies with pages of the same [profile] and with nothing else.
  /// [allows] is asked about every address before anything is loaded from it,
  /// also after redirects and for the parts of a page.
  Future<WebView> open({
    required String profile,
    required bool Function(Uri address) allows,
  });

  /// Forgets cookies and everything else that pages of [profile] have stored.
  Future<void> forget(String profile);
}

abstract interface class WebView {
  Uri? get address;
  String get title;

  /// Completes when the page and what it loads at first are there, or after
  /// [timeout] with what there is.
  Future<void> go(
    Uri address, {
    Duration timeout = const Duration(seconds: 30),
    CancelToken? cancel,
  });

  /// Returns false when there is nothing to go back to.
  Future<bool> back();

  /// Runs the body of an async function with [arguments] as its parameters, out
  /// of reach of the scripts of the page. Returns JSON.
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  });

  /// Touches the page like a finger, at a point of the visible part in CSS
  /// pixels.
  Future<void> tap(double x, double y);

  /// Completes when nothing was loaded and changed for a moment.
  Future<void> settled({Duration timeout = const Duration(seconds: 5)});

  Future<PhoneFile> picture({bool isWholePage = false});

  /// Questions a page asks with a dialog, downloads, new windows and refused
  /// addresses. None of them does anything by itself.
  Stream<WebNews> get news;

  Future<void> close();
}

enum WebNewsKind { dialog, download, window, refused, crashed }

@immutable
final class WebNews {
  const WebNews(this.kind, this.text, {this.address});

  final WebNewsKind kind;
  final String text;
  final Uri? address;
}
