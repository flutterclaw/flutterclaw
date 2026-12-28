import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'pictures.dart';

/// Web pages without a window.
abstract interface class WebViews {
  /// Opens an empty page.
  ///
  /// It shares cookies with pages of the same [profile] and with nothing else.
  ///
  /// [allows] is asked about every page and frame before anything is loaded
  /// from it, also after redirects, and about the parts of a page where the
  /// system lets an app decide about them (Android). It resolves the name.
  ///
  /// Everything the page loads goes through [proxy], an HTTP proxy on this
  /// phone that checks the address a name stands for at the moment it connects.
  /// Android has `ProxyController` for that (without the implicit rules, which
  /// leave out this phone), iOS 17 `WKWebsiteDataStore.proxyConfigurations`
  /// (without `allowFailover`). When the proxy does not answer, nothing is
  /// loaded.
  /// Before iOS 17 a content rule list refuses parts from hosts that are
  /// written as addresses or end in `localhost`, `local`, `lan` or `internal`,
  /// except [homeHosts]: `host` or `host:port`, allowed by the user.
  /// All pages that are open get the same [proxy].
  ///
  /// WebRTC would go around the proxy and reach the network at home, so a script
  /// that runs before all others in every page and frame takes
  /// `RTCPeerConnection` away. A page that asks for the camera, the microphone,
  /// the place or the clipboard is refused, and it can load no files and no
  /// content providers of this phone.
  Future<WebView> open({
    required String profile,
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
  });

  /// Emits when the system is short of memory. Broadcast.
  Stream<void> get memoryWarnings;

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
  /// of reach of the scripts of the page. Returns JSON. Its global object stays
  /// the same for as long as the document does.
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  });

  /// Touches the page like a finger, at a point of the visible part in CSS
  /// pixels.
  ///
  /// Where the system lets no app make a real touch, a script sends the events
  /// of one in one go: all of them to what lies there now, `pointerdown` before
  /// the others.
  Future<void> tap(double x, double y);

  /// Completes when nothing was loaded and changed for a moment.
  Future<void> settled({Duration timeout = const Duration(seconds: 5)});

  /// What the page looks like, as a JPEG or PNG whose longer side has at most
  /// [maxSize] pixels.
  ///
  /// It shows what a [run] has changed right before, also while nobody sees the
  /// page: that is how passwords and card numbers are covered.
  Future<PhoneFile> picture({bool isWholePage = false, int maxSize = 1600});

  /// Shows the page to the user, who does something only a person may do, such
  /// as signing in, and completes when they say that they are done. Returns
  /// false when the user closed it instead. Only while the app is on the screen.
  ///
  /// Above the page stand its host, because the agent can have been lured to a
  /// copy of the real one, and [reason] as something that [askedBy] says.
  Future<bool> letUserContinue({
    required String askedBy,
    required String reason,
    CancelToken? cancel,
  });

  /// Questions a page asks with a dialog, downloads, new windows and refused
  /// addresses. None of them does anything by itself.
  ///
  /// A good page can have a hundred refused parts, where the network blocks
  /// advertisements.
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
