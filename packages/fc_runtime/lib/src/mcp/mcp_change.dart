import '../kernel/kernel.dart';

/// A value of the keychain, and what it belongs to: a server, or the address as
/// people see it.
typedef Held = ({String about, String value});

/// The value for [about] in an [entry] of the keychain. One with a single value
/// does not say what that belongs to. [aboutOf] tells it; without that, whoever
/// asks knows that it is the right one.
String? heldFor(
  String? entry,
  String about, {
  String Function(String value)? aboutOf,
}) {
  if (entry == null) return null;
  if (!entry.contains('\t')) {
    return aboutOf == null || aboutOf(entry) == about ? entry : null;
  }
  for (final line in entry.split('\n')) {
    final at = line.indexOf('\t');
    if (at >= 0 && line.substring(0, at) == about) {
      return line.substring(at + 1);
    }
  }
  return null;
}

String heldLine(Held held) => '${held.about}\t${held.value}';

/// Secrets that change together with the configuration.
///
/// The configuration can refuse, and the app can end between any two writes.
/// While the change is under way, an entry therefore has the new value and the
/// old one, and `heldFor` takes the one for what the configuration says.
final class McpChange {
  McpChange(this._kernel);

  final Kernel _kernel;
  final List<_Entry> _entries = [];

  /// Puts [next] in the place of [before]. In the end the entry [key] is
  /// [settled]. [noteKey] is what the database says about the entry, which will
  /// be [note].
  void replace(
    String key, {
    required Held next,
    required Held? before,
    required String settled,
    String? noteKey,
    String? note,
  }) => _entries.add(
    _Entry(
      _kernel,
      key,
      during: [next, ?before].map(heldLine).join('\n'),
      settled: settled,
      noteKey: noteKey,
      note: note,
    ),
  );

  /// Deletes the entry [key] once nothing needs it any more.
  void delete(String key, {String? noteKey}) =>
      _entries.add(_Entry(_kernel, key, noteKey: noteKey));

  /// Makes the change around [configure]. If that fails, everything is as it
  /// was.
  Future<void> around(Future<void> Function() configure) async {
    try {
      for (final entry in _entries) {
        await entry.begin();
      }
      await configure();
    } on Object {
      for (final entry in _entries) {
        await entry.undo();
      }
      rethrow;
    }
    for (final entry in _entries) {
      await entry.settle();
    }
  }
}

final class _Entry {
  _Entry(
    this._kernel,
    this.key, {
    this.during,
    this.settled,
    this.noteKey,
    this.note,
  });

  final Kernel _kernel;
  final String key;

  /// Both values. Null when the entry is only deleted.
  final String? during;
  final String? settled;
  final String? noteKey;
  final String? note;
  String? _oldSecret;
  String? _oldNote;
  bool _hasBegun = false;

  Future<void> begin() async {
    if (during == null) return;
    _oldSecret = await _kernel.host.secrets.read(key);
    if (_oldSecret == settled && noteKey == null) return;
    _oldNote = noteKey == null ? null : _kernel.storage.read(noteKey!);
    _hasBegun = true;
    await _kernel.host.secrets.write(key, during!);
    _setNote([?note, ?_oldNote].join('\n'));
  }

  Future<void> undo() async {
    if (!_hasBegun) return;
    _setNote(_oldNote);
    try {
      await _setSecret(_oldSecret);
    } on Object {
      // The old value is still there, next to the new one. What went wrong
      // first is what the user has to know.
    }
  }

  Future<void> settle() async {
    if (during != null && !_hasBegun) return;
    _setNote(note);
    await _setSecret(settled);
  }

  void _setNote(String? value) {
    if (noteKey case final key?) _kernel.storage.write(key, value);
  }

  Future<void> _setSecret(String? value) => value == null
      ? _kernel.host.secrets.delete(key)
      : _kernel.host.secrets.write(key, value);
}
