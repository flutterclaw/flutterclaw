import 'dart:async';

import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../api/services.dart';
import '../this_phone.dart' show Live;
import 'node_link.dart';
import 'service_sign_in_run.dart';

final Logger _log = Logger('app.services');

/// The MCP servers whose tools the agents can use.
final class NodeServices implements Services {
  NodeServices(
    this._link, {
    required this._browse,
    required this._closeBrowser,
  }) {
    // The page that says "you can go back" is behind the user.
    asked.changes.listen((signIn) {
      if (signIn == null) unawaited(_close());
    });
  }

  final NodeLink _link;

  /// Shows a page in the browser above the app. Completes when it is closed.
  final Future<void> Function(Uri page) _browse;
  final Future<void> Function() _closeBrowser;

  late final Mirror<ServiceSignIn?> _asked = Mirror(null, askedSignIns);

  late final Mirror<List<McpServer>> _all = Mirror(const [], _serversOf);

  List<Mirror<Object?>> get mirrors => [_all, _asked];

  static Stream<List<McpServer>> _serversOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.runtime.mcp.servers), [
        catalogChanges(node, const {Catalog.tools, Catalog.config}),
      ]);

  @override
  Live<List<McpServer>> get all => _all.live;

  @override
  Future<List<ToolDescriptor>> toolsOf(String name) =>
      _link.read((node) => node.runtime.mcp.toolsFrom(name));

  @override
  Future<McpServer> save(
    McpServer service, {
    String? credential,
    Map<String, String> headers = const {},
  }) => _link.change(
    (node) => node.runtime.mcp.save(
      service,
      credential: credential,
      headers: headers,
    ),
  );

  @override
  Future<McpServer> saveProgram(
    McpServer service, {
    Map<String, String> values = const {},
  }) => _link.change(
    (node) => node.runtime.mcp.saveProgram(service, values: values),
  );

  @override
  Future<String> outputOf(String name) =>
      _link.read((node) => node.runtime.mcp.programOutput(name));

  @override
  Stream<ServiceStep> signIn(McpServer service) => withEnd(
    _link.watch(_signIn(service)).map((step) {
      // A code has to be seen first, so the user opens the page for it.
      if (step case ServiceInBrowser(:final signIn) when signIn.code == null) {
        // The app shows a way to open it as well.
        unawaited(
          openPage(signIn).catchError((Object error) {
            _log.warning('The browser did not open: ${error.runtimeType}');
          }),
        );
      }
      return step;
    }),
    _close,
  );

  static Stream<ServiceStep> Function(LocalNode node) _signIn(
    McpServer service,
  ) =>
      (node) => ServiceSignInRun(node.runtime, service).steps;

  @override
  Future<void> openPage(ServiceSignIn signIn) =>
      Future.sync(() => _browse(signIn.page));

  Future<void> _close() async {
    try {
      await _closeBrowser();
    } on Object catch (error) {
      _log.warning('The browser did not close: ${error.runtimeType}');
    }
  }

  @override
  Future<void> endedAt(String signInId, Uri address) =>
      _link.change(_ending(signInId, address));

  static Future<void> Function(LocalNode node) _ending(
    String signInId,
    Uri address,
  ) =>
      (node) => node.runtime.mcp.finishSignIn(signInId, redirect: address);

  @override
  Live<ServiceSignIn?> get asked => _asked.live;

  @override
  Future<void> cancelSignIn(String signInId) =>
      _link.change((node) async => node.runtime.mcp.cancelSignIn(signInId));

  @override
  Future<McpServer> removeCredential(String name) =>
      _link.change((node) => node.runtime.mcp.removeCredential(name));

  @override
  Future<void> remove(String name) =>
      _link.change((node) => node.runtime.mcp.remove(name));

  @override
  Future<McpServer> reconnect(String name) =>
      _link.change((node) => node.runtime.mcp.reconnect(name));
}
