import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'chrome_spec.dart';
import 'platform_call.dart';

/// Drives the system's own bars, which float above the Flutter view on iOS 26
/// and later.
///
/// Pages and the shell register a claim. The claims of what is really on the
/// screen become one [ChromeSpec], sent at most once per frame and only when it
/// has changed: UIKit then sees a page change as one update and morphs the glass
/// from one set of buttons to the next.
final class NativeChrome {
  NativeChrome() {
    _channel.setMethodCallHandler(_onCall);
  }

  static const _channel = MethodChannel('ai.flutterclaw/design/chrome');

  final List<ChromeShellClaim> _shells = [];
  final List<ChromePageClaim> _pages = [];
  final ValueNotifier<ChromeSpec> _spec = ValueNotifier(const ChromeSpec());
  final Set<String> _art = {};
  Map<String, Object?>? _sent;
  bool _scheduled = false;
  bool _closed = false;
  int _nextPage = 1;
  int _inFlight = 0;

  /// Accent, badge, and the text on a badge.
  (int, int, int) _colors = (0, 0, 0);
  final _settled = _Signal();

  /// What the bars show now. The tests of the app draw it.
  ValueListenable<ChromeSpec> get spec => _spec;

  /// [accent] is for what is selected and for the main action, [badge] and
  /// [onBadge] for a count that waits for the user.
  void setColors({
    required Color accent,
    required Color badge,
    required Color onBadge,
  }) {
    final next = (accent.toARGB32(), badge.toARGB32(), onBadge.toARGB32());
    if (next == _colors) return;
    _colors = next;
    _schedule();
  }

  /// Whether the bars on the screen, and with them the insets of the window, are
  /// still those from before the last change.
  bool get isSettling => _scheduled || _inFlight > 0;

  /// Fires when [isSettling] becomes false.
  Listenable get settled => _settled;

  ChromeShellClaim claimShell() {
    final claim = ChromeShellClaim._(this);
    _shells.add(claim);
    return claim;
  }

  ChromePageClaim claimPage() {
    final claim = ChromePageClaim._(this, _nextPage++);
    _pages.add(claim);
    return claim;
  }

  /// Whether the picture [key] has been sent.
  bool hasArt(String key) => _art.contains(key);

  /// Sends the picture that a title refers to with [ChromeColumn.art]. The other
  /// side keeps it until the app ends.
  void sendArt(String key, Uint8List png, double scale) {
    if (!_art.add(key)) return;
    callPlatform(
      _channel.invokeMethod<void>('art', {
        'key': key,
        'png': png,
        'scale': scale,
      }),
      'sending the picture of a title',
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _channel.setMethodCallHandler(null);
    _spec.dispose();
    _settled.dispose();
  }

  void _schedule() {
    if (_scheduled || _closed) return;
    _scheduled = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _scheduled = false;
        if (_closed) return;
        _flush();
        if (!isSettling) _settled();
      })
      ..ensureVisualUpdate();
  }

  void _flush() {
    final shell = _shells.where((claim) => claim._active).lastOrNull;
    // Two pages can be current in the same place for a moment. The one that
    // came last is on top.
    final columns = <int, ChromePageClaim>{};
    for (final claim in _pages) {
      if (claim._column != null) columns[claim._pane] = claim;
    }
    final next = ChromeSpec(
      shell: shell?._shell,
      columns: [
        for (final pane in columns.keys.toList()..sort())
          columns[pane]!._column!,
      ],
      bare: _pages.any((claim) => claim._bare),
      accent: _colors.$1,
      badge: _colors.$2,
      onBadge: _colors.$3,
    );
    final payload = next.toMap();
    if (samePayload(payload, _sent)) return;
    _sent = payload;
    _spec.value = next;
    _inFlight++;
    // The answer comes when the window has its new insets.
    askPlatform<void>(
      _channel.invokeMethod('update', payload),
      'updating the bars',
    ).whenComplete(() {
      _inFlight--;
      if (!_closed && !isSettling) _settled();
    });
  }

  /// The bars changed by themselves. If the app does not follow, they have to go
  /// back to what it shows.
  void _resend() {
    _sent = null;
    _schedule();
  }

  Future<void> _onCall(MethodCall call) async {
    final args = (call.arguments as Map<Object?, Object?>?) ?? const {};
    final path = [
      for (final index in (args['path'] as List<Object?>?) ?? const [])
        index! as int,
    ];
    final shell = _shells.where((claim) => claim._active).lastOrNull;
    ChromePageClaim? page() => _pages
        .where((claim) => claim.id == args['page'] && claim._column != null)
        .firstOrNull;
    switch (call.method) {
      case 'tab':
        shell?.onTab?.call(args['id']! as String);
        _resend();
      case 'shellItem':
        shell?.onItem?.call(args['id']! as String, path);
      case 'sidebar':
        shell?.onSidebar?.call(args['shown']! as bool);
        _resend();
      case 'accessory':
        shell?.onAccessory?.call();
      case 'item':
        page()?.onItem?.call(args['id']! as String, path);
      case 'back':
        page()?.onBack?.call();
      case 'title':
        page()?.onTitle?.call(path);
      default:
        throw MissingPluginException('No bar event ${call.method}');
    }
  }
}

class _Signal extends ChangeNotifier {
  void call() => notifyListeners();
}

/// A tap on a button, or on an entry of its menu if the path is not empty.
typedef ChromeItemHandler = void Function(String id, List<int> path);

/// The request of a shell for a tab bar or a sidebar.
final class ChromeShellClaim {
  ChromeShellClaim._(this._chrome);

  final NativeChrome _chrome;
  ChromeShell? _shell;
  bool _active = false;

  ValueChanged<String>? onTab;
  ChromeItemHandler? onItem;

  /// The user opened or closed the sidebar.
  ValueChanged<bool>? onSidebar;
  VoidCallback? onAccessory;

  void update(ChromeShell shell, {required bool active}) {
    _shell = shell;
    _active = active;
    _chrome._schedule();
  }

  void release() {
    _chrome
      .._shells.remove(this)
      .._schedule();
  }
}

/// The request of a page for a bar at its top.
final class ChromePageClaim {
  ChromePageClaim._(this._chrome, this.id);

  final NativeChrome _chrome;

  /// The [ChromeColumn.page] of this claim.
  final int id;
  ChromeColumn? _column;
  bool _bare = false;
  int _pane = 0;

  ChromeItemHandler? onItem;
  VoidCallback? onBack;

  /// A tap on the title, with the entry of its menu if it has one.
  ValueChanged<List<int>>? onTitle;

  /// Shows [column] at the place [pane], counted from the start edge. Null gives
  /// the place up without giving up the claim.
  void update(ChromeColumn? column, {int pane = 0}) {
    _column = column;
    _bare = false;
    _pane = pane;
    _chrome._schedule();
  }

  /// The page is in front and has no bars at all.
  void updateBare() {
    _column = null;
    _bare = true;
    _chrome._schedule();
  }

  void release() {
    _chrome
      .._pages.remove(this)
      .._schedule();
  }
}

/// Gives the pages below the bars of the system. Absent where Flutter draws the
/// bars.
class NativeChromeScope extends InheritedWidget {
  const NativeChromeScope({
    required this.chrome,
    required super.child,
    super.key,
  });

  final NativeChrome? chrome;

  static NativeChrome? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NativeChromeScope>()?.chrome;

  @override
  bool updateShouldNotify(NativeChromeScope oldWidget) =>
      chrome != oldWidget.chrome;
}
