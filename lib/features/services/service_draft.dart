import 'package:flutter/widgets.dart';

import '../../app/parts/address.dart';
import '../../local/this_phone.dart';
import 'service_names.dart';

/// A service the user is about to add or to change, with the fields that belong
/// to it. It stays while the text it came from is still being typed.
final class ServiceDraft {
  ServiceDraft([this.before]) {
    final before = this.before;
    if (before == null) return;
    name.text = before.title ?? serviceTitle(before.name);
    _added.addAll(before.headers);
  }

  /// The service as it is, when it is being changed.
  final McpServer? before;

  final TextEditingController name = TextEditingController();

  /// The key for a service with an address.
  final TextEditingController key = TextEditingController();

  /// What it needs besides: the values for the variables of a program, or for
  /// the headers that go to an address.
  final Map<String, TextEditingController> values = {};

  /// Whether to add it, when there are several.
  bool isWanted = true;
  late McpWish wish;
  String _givenKey = '';
  final Map<String, String> _givenValues = {};
  final Set<String> _added = {};
  final Set<String> _removed = {};

  McpProgram? get program =>
      wish.program?.copyWith(variables: values.keys.toSet());

  bool get isProgram => wish.program != null;

  ReadAddress get address => readAddress(wish.url ?? '');

  bool get isContainer => isProgram && McpProgramKind.of(program!).isContainer;

  /// Whether it can be saved as it stands, apart from its name.
  bool get isComplete => isProgram ? !isContainer : address is GoodAddress;

  /// Whether it is still the service it was, as far as keys and permissions go:
  /// the same program, or the same host.
  bool get isSame => switch ((before?.program, before?.url)) {
    (final old?, _) =>
      isProgram &&
          McpProgramKind.of(old).source == McpProgramKind.of(program!).source,
    (_, final old?) => switch (address) {
      GoodAddress(:final url) =>
        !isProgram &&
            url.host == old.host &&
            url.port == old.port &&
            url.scheme == old.scheme,
      _ => false,
    },
    _ => false,
  };

  /// Whether something has to be allowed: a program, or a change of one.
  bool get asksToRun {
    if (!isProgram) return false;
    final old = before?.program;
    return old == null || !old.isSame(_wanted!) || _typedValues.isNotEmpty;
  }

  /// Whether the keychain has a value for [name] that stays.
  bool isSaved(String name) =>
      isSame &&
      (isProgram
          ? before!.hasCredential &&
                before!.program!.variables.contains(name) &&
                !before!.program!.missing.contains(name)
          : before!.headers.contains(name));

  bool get isKeySaved => isSame && !isProgram && before!.hasCredential;

  /// Follows the text above it. What the user has typed into a field stays.
  void follow(McpWish next) {
    wish = next;
    _givenKey = _fill(key, next.token ?? '', _givenKey);
    _follow();
  }

  void _follow() {
    final given = isProgram
        ? wish.values
        : {
            for (final MapEntry(:key, :value) in wish.headers.entries)
              key.toLowerCase(): value,
          };
    final names = {
      ...?wish.program?.variables,
      ...given.keys,
      // Of the names the user added, those that make sense here.
      for (final name in _added)
        if (canName(name)) name,
    }..removeAll(_removed);
    values.removeWhere((name, field) {
      if (names.contains(name)) return false;
      field.dispose();
      _givenValues.remove(name);
      return true;
    });
    for (final name in names) {
      _givenValues[name] = _fill(
        values[name] ??= TextEditingController(),
        given[name] ?? '',
        _givenValues[name] ?? '',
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

  /// Whether a variable or a header can have this [name].
  bool canName(String name) =>
      isProgram ? isVariableName(name) : isHeader(name, '');

  /// Asks for one more value.
  void add(String name) {
    final plain = isProgram ? name : name.toLowerCase();
    _removed.remove(plain);
    _added.add(plain);
    _follow();
  }

  void remove(String name) {
    _removed.add(name);
    _added.remove(name);
    _follow();
  }

  /// A name for it if the user does not type one. Empty when nothing says one.
  String get suggestion => switch (address) {
    _ when before != null => before!.name,
    _ when wish.name.isNotEmpty => serviceId(wish.name),
    GoodAddress(:final url) => nameFromHost(url.host),
    _ => '',
  };

  /// The identifier it gets, which may be among [taken] if the user typed it.
  String idAmong(Set<String> taken) {
    if (before case final before?) return before.name;
    final typed = serviceId(name.text);
    if (typed.isNotEmpty) return typed;
    return freeId(suggestion.isEmpty ? 'service' : suggestion, taken);
  }

  /// What was typed for its name, if [id] does not read like that anyway.
  String? _titleFor(String id) {
    final typed = name.text.trim();
    return typed.isEmpty || typed == serviceTitle(id) ? null : typed;
  }

  /// What was typed that must not be repeated by anybody.
  List<String> get secrets => [
    key.text.trim(),
    for (final value in values.values) value.text.trim(),
  ];

  Map<String, String> get _typedValues => {
    for (final MapEntry(:key, :value) in values.entries)
      if (value.text.trim().isNotEmpty) key: value.text.trim(),
  };

  /// The program with the files it may use, which another one has to be given
  /// anew.
  McpProgram? get _wanted => program?.copyWith(
    workspaceOf: () => isSame ? before!.program!.workspaceOf : null,
  );

  /// [now] is the service as it is stored by now, when it is being changed.
  Future<void> saveAs(String id, Services services, {McpServer? now}) async {
    final title = _titleFor(id);
    if (_wanted case final program?) {
      if (!asksToRun) {
        await services.save(now!.copyWith(title: () => title));
        return;
      }
      await services.saveProgram(
        McpServer.program(
          name: id,
          title: title,
          program: program,
          isEnabled: now?.isEnabled ?? true,
          agentIds: now?.agentIds,
        ),
        values: _typedValues,
      );
    } else if (address case GoodAddress(:final url)) {
      final token = key.text.trim();
      await services.save(
        McpServer(
          name: id,
          title: title,
          url: url,
          isEnabled: now?.isEnabled ?? true,
          agentIds: now?.agentIds,
        ),
        credential: token.isEmpty ? null : token,
        headers: {
          for (final name in before?.headers ?? const <String>{})
            if (!values.containsKey(name)) name: '',
          ..._typedValues,
        },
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
