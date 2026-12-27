import '../model/content.dart';
import '../model/request.dart';

final RegExp _invalid = RegExp('[^A-Za-z0-9_-]');
const int _maxLength = 64;

/// Translates tool names between the runtime and a provider.
///
/// Every wire accepts letters, digits, `_` and `-` up to 64 characters. Some
/// providers also keep a few names for tools of their own and either refuse
/// ours or run theirs instead.
final class ToolNames {
  ToolNames(LlmRequest request, {Set<String> reserved = const {}}) {
    final names = {
      for (final tool in request.tools) tool.name,
      // Tools that were removed since still appear in the history.
      for (final message in request.messages)
        for (final part in message.parts)
          if (part is ToolCallPart) part.name,
    };
    final taken = {
      for (final name in names)
        if (_isFine(name, reserved)) name,
    };
    for (final name in names) {
      if (taken.contains(name) && _isFine(name, reserved)) continue;
      var base = name.replaceAll(_invalid, '_');
      if (base.isEmpty || reserved.contains(base)) base = 'app_$base';
      if (base.length > _maxLength) base = base.substring(0, _maxLength);
      var wire = base;
      for (var n = 2; !taken.add(wire); n++) {
        final suffix = '_$n';
        final room = _maxLength - suffix.length;
        wire = '${base.length > room ? base.substring(0, room) : base}$suffix';
      }
      _toWire[name] = wire;
      _fromWire[wire] = name;
    }
  }

  final Map<String, String> _toWire = {};
  final Map<String, String> _fromWire = {};

  static bool _isFine(String name, Set<String> reserved) =>
      name.isNotEmpty &&
      name.length <= _maxLength &&
      !reserved.contains(name) &&
      !_invalid.hasMatch(name);

  String toWire(String name) => _toWire[name] ?? name;

  String fromWire(String name) => _fromWire[name] ?? name;
}
