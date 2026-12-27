/// The names of services: lowercase identifiers, which become part of the names
/// of their tools.
library;

/// An identifier out of what somebody typed. Empty when nothing of it can be
/// used.
String serviceId(String text) {
  final id = text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  return id.length > 64 ? id.substring(0, 64) : id;
}

/// A name to suggest for the service at [host]: `notion` for
/// `mcp.notion.example`. Empty for an address that says nothing.
String nameFromHost(String host) {
  if (RegExp(r'^[\d.]+$').hasMatch(host) || host.contains(':')) return '';
  final labels = host.split('.');
  while (labels.length > 1 &&
      const ['mcp', 'api', 'www'].contains(labels.first)) {
    labels.removeAt(0);
  }
  return serviceId(labels.first);
}

/// [id] if it is free, or else with the first free number.
String freeId(String id, Set<String> taken) {
  if (!taken.contains(id)) return id;
  for (var number = 2; ; number++) {
    final next = '$id-$number';
    if (!taken.contains(next)) return next;
  }
}

/// How an identifier reads: `home-assistant` is "Home assistant".
String serviceTitle(String id) {
  final words = id.replaceAll(RegExp('[-_]+'), ' ').trim();
  if (words.isEmpty) return id;
  return words[0].toUpperCase() + words.substring(1);
}

/// What a tool of the service [id] is called for people.
String serviceToolTitle(String tool, String id) {
  final server = id
      .replaceAll(RegExp('[^A-Za-z0-9_]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  final own = tool.startsWith('mcp_${server}_')
      ? tool.substring(server.length + 5)
      : tool;
  return serviceTitle(own);
}
