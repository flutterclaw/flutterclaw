import 'package:flutter/widgets.dart';

import '../../app/parts/address.dart';
import '../../local/this_phone.dart';
import 'service_names.dart';

/// A service the user is about to add, with the fields that belong to it. It
/// stays while the text it came from is still being typed.
final class ServiceDraft {
  final TextEditingController name = TextEditingController();

  /// The key for a service with an address.
  final TextEditingController key = TextEditingController();

  /// The values for the variables of a program.
  final Map<String, TextEditingController> values = {};

  /// Whether to add it, when there are several.
  bool isWanted = true;
  late McpWish wish;
  String _givenKey = '';
  final Map<String, String> _givenValues = {};

  McpProgram? get program => wish.program;

  ReadAddress get address => readAddress(wish.url ?? '');

  bool get isContainer =>
      program != null && McpProgramKind.of(program!).isContainer;

  /// Whether it can be added as it stands, apart from its name.
  bool get isComplete =>
      program == null ? address is GoodAddress : !isContainer;

  /// Follows the text above it. What the user has typed into a field stays.
  void follow(McpWish next) {
    wish = next;
    _givenKey = _fill(key, next.token ?? '', _givenKey);
    final variables = next.program?.variables ?? const {};
    values.removeWhere((name, field) {
      if (variables.contains(name)) return false;
      field.dispose();
      _givenValues.remove(name);
      return true;
    });
    for (final variable in variables) {
      _givenValues[variable] = _fill(
        values[variable] ??= TextEditingController(),
        next.values[variable] ?? '',
        _givenValues[variable] ?? '',
      );
    }
  }

  static String _fill(
    TextEditingController field,
    String given,
    String before,
  ) {
    if (field.text == before) field.text = given;
    return given;
  }

  /// A name for it if the user does not type one. Empty when nothing says one.
  String get suggestion => switch (address) {
    _ when wish.name.isNotEmpty => serviceId(wish.name),
    GoodAddress(:final url) => nameFromHost(url.host),
    _ => '',
  };

  /// The typed name, or one that is not among [taken].
  String idAmong(Set<String> taken) {
    final typed = serviceId(name.text);
    if (typed.isNotEmpty) return typed;
    return freeId(suggestion.isEmpty ? 'service' : suggestion, taken);
  }

  /// What was typed that must not be repeated by anybody.
  List<String> get secrets => [
    key.text.trim(),
    for (final value in values.values) value.text.trim(),
  ];

  Future<void> saveAs(String id, Services services) async {
    final program = this.program;
    if (program != null) {
      await services.saveProgram(
        McpServer.program(name: id, program: program),
        values: {
          for (final MapEntry(:key, :value) in values.entries)
            if (value.text.trim().isNotEmpty) key: value.text.trim(),
        },
      );
    } else if (address case GoodAddress(:final url)) {
      final token = key.text.trim();
      await services.save(
        McpServer(name: id, url: url),
        credential: token.isEmpty ? null : token,
      );
    }
  }

  void dispose() {
    name.dispose();
    key.dispose();
    for (final value in values.values) {
      value.dispose();
    }
  }
}
