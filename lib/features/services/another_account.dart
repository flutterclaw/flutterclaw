import 'package:fc_design/fc_design.dart';
import 'package:fc_runtime/fc_runtime.dart' show hasStars;
import 'package:flutter/widgets.dart';

import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'connect_sheet.dart';
import 'service_names.dart';

/// Whether [service] is used with an account, so that there may be another one.
bool hasAccount(McpServer service) {
  final url = service.url;
  // With a key in the address, another account has another address.
  if (url == null || hasStars(url)) return false;
  return service.signIn == McpSignIn.active ||
      service.hasCredential &&
          switch (Connector.of(service)?.login) {
            ConnectorLogin.signIn || ConnectorLogin.key => true,
            ConnectorLogin.none || null => false,
          };
}

/// Asks what to call it, and connects another account at [service].
Future<void> addAccount(
  BuildContext context,
  WidgetRef ref,
  McpServer service,
) async {
  final words = context.words;
  final name = await showFcPrompt(
    context,
    title: words.connectorAnother,
    message: words.connectorAnotherText,
    hint: words.connectorAnotherHint,
    confirm: words.appAdd,
  );
  final account = name?.trim() ?? '';
  if (account.isEmpty || !context.mounted) return;
  final all = ref.read(thisPhoneProvider).services.all.value;
  await connectAnother(context, _another(service, account, all));
}

/// A server at the address of [service]. Its title differs from all others,
/// because agents tell its tools from theirs by that.
McpServer _another(McpServer service, String account, List<McpServer> all) {
  final connector = Connector.of(service);
  final title = connector?.title ?? service.title ?? serviceTitle(service.name);
  final short = _cut(account, 24);
  // The runtime keeps 60 characters of a title, and they differ at the end.
  String titled(String account) => '${_cut(title, 30)} ($account)';
  final taken = {for (final other in all) other.title};
  var called = short;
  for (var number = 2; taken.contains(titled(called)); number++) {
    called = '$short $number';
  }
  final id = connector?.id ?? service.name;
  return McpServer(
    name: freeId(serviceId('${_cut(id, 30)}-$called'), {
      for (final other in all) other.name,
    }),
    url: service.url!,
    title: titled(called),
  );
}

/// [text] with at most [length] code units, without half a letter at the end.
String _cut(String text, int length) {
  final kept = StringBuffer();
  for (final letter in text.characters) {
    if (kept.length + letter.length > length) break;
    kept.write(letter);
  }
  return '$kept'.trim();
}
