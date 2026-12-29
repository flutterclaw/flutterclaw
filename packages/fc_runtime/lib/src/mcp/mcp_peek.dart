import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/refusal.dart';
import '../kernel/kernel.dart';
import '../kernel/refuse.dart';
import '../tools/net/address_guard.dart';
import '../tools/net/safe_http.dart';
import 'mcp_connection.dart';
import 'mcp_listing.dart';
import 'mcp_protocol.dart';

const Duration _peekTime = Duration(seconds: 6);

/// What `McpService.peek` promises.
Future<List<String>> peekAt(
  Uri url,
  SafeHttp http,
  Kernel kernel, {
  required CancelToken cancel,
}) async {
  if (refusalOfUrl(url) case final problem?) throw invalid('url', problem);
  final connection = McpConnection(
    url: url,
    http: http,
    credentials: () async => const {},
    appVersion: kernel.identity.version,
    onToolsChanged: () {},
    reach: const PublicReach(),
  );
  final deadline = cancel.child();
  final timer = Timer(_peekTime, () => deadline.cancel('too slow'));
  try {
    final found = await listTools(
      connection,
      identity: '$url',
      name: url.host,
      now: kernel.now,
      cancel: deadline,
    );
    return [for (final tool in found.tools) tool.name];
  } on McpLoginRequired catch (error) {
    throw RuntimeRefusal(
      RefusalReason.invalidParams,
      field: 'credential',
      detail: error.message,
    );
  } on McpException catch (error) {
    throw invalid('url', error.message);
  } on CancelledException {
    cancel.throwIfCancelled();
    throw invalid('url', '${url.host} does not answer.');
  } finally {
    timer.cancel();
    deadline.dispose();
    unawaited(connection.close());
  }
}
