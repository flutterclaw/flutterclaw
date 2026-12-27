import 'dart:convert';

import 'package:crypto/crypto.dart';

const int _maxLength = 64;

/// Gives every tool of every server a name of its own.
///
/// [tools] has the tool names by server. The result has the same shape with
/// `mcp_<server>_<tool>` for each. A name that is too long or already taken gets
/// a hash of where it comes from, so it is the same after every start.
Map<String, Map<String, String>> nameMcpTools(
  Map<String, Iterable<String>> tools,
) {
  final taken = <String>{};
  final names = <String, Map<String, String>>{};
  for (final server in tools.keys.toList()..sort()) {
    final own = names[server] = {};
    for (final tool in tools[server]!.toSet().toList()..sort()) {
      var name = 'mcp_${_clean(server)}_${_clean(tool)}';
      if (name.length > _maxLength || !taken.add(name.toLowerCase())) {
        final hash = sha256
            .convert(utf8.encode('$server\u0000$tool'))
            .toString()
            .substring(0, 8);
        final keep = _maxLength - hash.length - 1;
        name =
            '${name.length > keep ? name.substring(0, keep) : name}'
            '_$hash';
        taken.add(name.toLowerCase());
      }
      own[tool] = name;
    }
  }
  return names;
}

String _clean(String text) {
  final clean = text
      .replaceAll(RegExp('[^A-Za-z0-9_]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return clean.isEmpty ? 'x' : clean;
}
