import 'package:fc_whatsapp/src/wire/address.dart';
import 'package:fc_whatsapp/src/wire/node.dart';

/// Writes stanzas as lines that are the same for two clients that did the same:
/// without keys, times and what else is random, and with small numbers in the place
/// of ids.
final class Outliner {
  final Map<String, String> _ids = {};

  /// Queries choose their own ids, and nobody else sees them.
  static const _random = {'sid', 't'};

  /// Whatever a client can bring in any order.
  static const _unordered = {'message', 'participants', 'list', 'key'};

  /// Upstream sends a reporting token only when the random length of the padding is
  /// a lucky one, because it makes the token of the padded message.
  static const _ignored = {'reporting'};

  /// The fake server counts what it sends.
  static final RegExp _count = RegExp(r'-\d+$');

  List<String> of(WaNode node) => _lines(node, 0);

  List<String> _lines(WaNode node, int depth) {
    final words = [node.tag];
    for (final name in node.attributes.keys.toList()..sort()) {
      final value = node.attributes[name]!;
      if (name == 'id' && node.tag == 'iq') continue;
      final isId = name == 'id' && value.length > 16;
      words.add(
        '$name=${_random.contains(name)
            ? '*'
            : isId
            ? _ids[value] ??= '#${_ids.length + 1}'
            : name == 'id'
            ? value.replaceFirst(_count, '')
            : value}',
      );
    }
    final content = node.bytes;
    final isSecret = node.tag == 'enc' || node.tag == 'device-identity';
    if (content != null) words.add(isSecret ? '[…]' : '[${content.length}]');
    final children = [
      if (content == null)
        for (final child in node.children)
          if (!_ignored.contains(child.tag)) _lines(child, depth + 1),
    ];
    if (_unordered.contains(node.tag)) {
      children.sort((a, b) => a.join().compareTo(b.join()));
    }
    return ['${'  ' * depth}${words.join(' ')}', ..._withoutTwins(children)];
  }

  /// Equal parts that follow each other count as one with a number.
  static Iterable<String> _withoutTwins(List<List<String>> parts) sync* {
    for (var i = 0; i < parts.length;) {
      var end = i + 1;
      while (end < parts.length && parts[end].join() == parts[i].join()) {
        end++;
      }
      final [first, ...rest] = parts[i];
      yield end - i == 1 ? first : '$first x${end - i}';
      yield* rest;
      i = end;
    }
  }
}

/// What the server says when [from] calls.
WaNode callFrom(WaAddress from) => WaNode(
  'call',
  attributes: {'id': 'call-1', 'from': from.jid, 't': '1798762000'},
  children: [
    WaNode(
      'offer',
      attributes: {'call-id': 'C1', 'call-creator': from.withDevice(0).jid},
    ),
  ],
);
