import 'package:fc_core/fc_core.dart';
import 'package:meta/meta.dart';

import 'pictures.dart';
import 'sign_ins.dart';

/// Web pages without a window.
abstract interface class WebViews {
  /// Opens an empty page.
  ///
  /// It shares cookies with all other pages, whichever agent they belong to: where
  /// the user has signed in for one of them, the others are signed in as well. They
  /// stay until [forget], and nothing else on the phone sees them.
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
  ///
  /// Every `prompt` of the page goes to [answers] before anybody else hears of
  /// it, and the page waits for that. What it returns is the answer. Null leaves
  /// it a question of the page. This is how scripts of ours can ask something
  /// that only one page of all may do.
  ///
  /// To the sites the page is the normal browser of the phone.
  Future<WebView> open({
    required Future<bool> Function(Uri address) allows,
    required Uri proxy,
    Set<String> homeHosts = const {},
    String? Function(String question)? answers,
  });

  /// Emits when the system is short of memory. Broadcast.
  Stream<void> get memoryWarnings;

  /// The cookies all pages share. For what the user knows of: a site is asked
  /// about only when it was open in the conversation.
  WebCookies get cookies;

  SignInShelf get signIns;

  /// Closes all pages and forgets cookies, everything else that sites have
  /// stored, and [signIns].
  Future<void> forget();

  /// Emits when [forget] begins, for whoever still holds something. Broadcast.
  Stream<void> get endings;
}

/// What sites leave in the browser, for the address of a page.
abstract interface class WebCookies {
  /// Everything that is sent to [page], also what scripts cannot read. Android
  /// leaves out what is for other paths.
  Future<List<WebCookie>> of(Uri page);

  /// False when the system does not take it.
  Future<bool> set(Uri page, WebCookie cookie);

  /// A cookie is only found with the domain and the path it was set with.
  Future<void> delete(Uri page, WebCookie cookie);
}

abstract interface class WebView {
  Uri? get address;
  String get title;

  /// Every address the page comes to, also on the way to another one and while
  /// the user has it. Broadcast.
  Stream<Uri> get visits;

  /// Completes when the page and what it loads at first are there, or after
  /// [timeout] with what there is.
  Future<void> go(
    Uri address, {
    Duration timeout = const Duration(seconds: 30),
    CancelToken? cancel,
  });

  /// Returns false when there is nothing to go back to.
  Future<bool> back();

  /// Returns false when there is nothing to go forward to.
  Future<bool> forward();

  /// What the page says to sites that it is.
  String get userAgent;

  /// Goes on with an empty page that is like [dress], because what a page is can
  /// only be said when it is made. The old one is gone, with what lay before it.
  Future<void> dress(PageDress dress);

  /// Runs the body of an async function with [arguments] as its parameters, out
  /// of reach of the scripts of the page. Returns JSON. Its global object stays
  /// the same for as long as the document does.
  Future<Object?> run(
    String body, {
    Map<String, Object?> arguments = const {},
    Duration timeout = const Duration(seconds: 15),
  });

  /// Runs [body] as [run] does, but as a script of the page itself. For what
  /// the user has allowed to run there.
  ///
  /// Throws a [PhoneFailed] when it cannot be started.
  Future<Object?> runInPage(
    String body, {
    Duration timeout = const Duration(seconds: 30),
  });

  /// Scripts that run in every document that is opened from now on, before its
  /// own and in place of those that were set before.
  Future<void> startWith(List<String> scripts);

  /// Everything that is sent to the page that is open, also what its scripts
  /// cannot read.
  Future<List<WebCookie>> cookies();

  /// Returns false when the system does not take it.
  Future<bool> setCookie(WebCookie cookie);

  /// A cookie is only found with the domain and the path it was set with.
  Future<void> deleteCookie(WebCookie cookie);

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
  ///
  /// [part] is a part of what is visible, in CSS pixels.
  Future<PhoneFile> picture({
    bool isWholePage = false,
    int maxSize = 1600,
    PagePart? part,
  });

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
  /// addresses. None of them does anything by itself. A window that was asked
  /// for has been heard of when [settled] completes.
  ///
  /// A good page can have a hundred refused parts, where the network blocks
  /// advertisements.
  Stream<WebNews> get news;

  Future<void> close();
}

typedef PagePart = ({double left, double top, double width, double height});

/// What a page can load besides itself.
enum PageLoads { images, fonts, styles, media, scripts }

/// How a page looks to the site, and the site to the agent.
@immutable
final class PageDress {
  const PageDress({
    this.userAgent,
    this.width = 412,
    this.height = 860,
    this.blocked = const {},
  });

  /// Null for that of the normal browser of the phone.
  final String? userAgent;

  /// In CSS pixels. Once the user has seen the page it is as large as it was for
  /// them.
  final int width;
  final int height;

  /// What is not loaded, as far as the system can tell what something is.
  final Set<PageLoads> blocked;

  /// The same with the user agent of the normal browser.
  PageDress get asNormal =>
      PageDress(width: width, height: height, blocked: blocked);
}

@immutable
final class WebCookie {
  const WebCookie({
    required this.name,
    this.value = '',
    this.domain,
    this.path = '/',
    this.expires,
    this.isSecure = false,
    this.isHttpOnly = false,
    this.sameSite,
  });

  final String name;
  final String value;

  /// Null for the host of the page alone.
  final String? domain;
  final String path;

  /// Null when it goes with the browser, or when the system does not say.
  final DateTime? expires;
  final bool isSecure;

  /// Whether it is hidden from the scripts of the page.
  final bool isHttpOnly;

  /// Null when the system does not say, as on Android.
  final SameSite? sameSite;
}

/// When a cookie goes along with what pages of other sites load.
enum SameSite { none, lax, strict }

enum WebNewsKind { dialog, download, window, refused, crashed }

@immutable
final class WebNews {
  const WebNews(this.kind, this.text, {this.address});

  final WebNewsKind kind;
  final String text;
  final Uri? address;
}
