import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:fc_client/fc_client.dart' show Live, LiveValue;
import 'package:fc_design/fc_design.dart' show FcAppearance;
import 'package:logging/logging.dart';

import '../services/recordings.dart' show PlaySpeed;
import 'lock_after.dart';
import 'picture_loading.dart';

export 'lock_after.dart';
export 'picture_loading.dart';

final Logger _log = Logger('app.preferences');

/// The settings of the app itself, which no other machine has to know about. Kept
/// in one small file that is read before the first frame.
final class Preferences {
  Preferences._(this._file, this._values);

  /// Reads [file]. A missing or damaged one counts as empty. One that cannot be
  /// read now, see [readAgain], counts as empty until it can.
  factory Preferences.read(File file) {
    final values = _valuesIn(file);
    return Preferences._(file, {...?values}).._isUnread = values == null;
  }

  /// Without a file, for tests.
  factory Preferences.inMemory([Map<String, Object?> values = const {}]) =>
      Preferences._(null, {...values});

  final File? _file;
  final Map<String, Object?> _values;
  final Map<String, Preference<Object?>> _made = {};

  /// All that somebody has asked for.
  final List<Preference<Object?>> _live = [];
  Future<void>? _writing;
  bool _isDirty = false;

  /// The file is there and could not be read. It is never written over then.
  bool _isUnread = false;

  /// What has changed since the file could not be read.
  final Set<String> _changed = {};

  late final Preference<FcAppearance> appearance = _choice(
    'appearance',
    FcAppearance.values,
    FcAppearance.system,
  );

  /// Android takes its colors from the wallpaper.
  late final Preference<bool> wallpaperColors = _flag('wallpaper_colors', true);

  /// Null follows the phone.
  late final Preference<Locale?> language = Preference._(
    this,
    'language',
    null,
    (value) => switch (value) {
      final String tag when tag.isNotEmpty => Locale(tag),
      _ => null,
    },
    (locale) => locale?.languageCode,
  );

  /// The return key of a keyboard sends instead of starting a new line.
  late final Preference<bool> returnSends = _flag('return_sends', false);
  late final Preference<bool> haptics = _flag('haptics', true);

  /// Shows the reasoning of models in chats.
  late final Preference<bool> showThoughts = _flag('show_thoughts', true);

  /// Whether pictures from the web in answers are loaded without a tap. Those
  /// whose address may carry something private ask in any case.
  late final Preference<PictureLoading> webPictures = _choice(
    'web_pictures',
    PictureLoading.values,
    PictureLoading.always,
  );

  /// Hides what is on the screen in the list of recent apps.
  late final Preference<bool> privateScreen = _flag('private_screen', false);

  /// Asks who holds the phone before anything is shown. Change it only with
  /// `AppLock.turn`.
  late final Preference<bool> isLocked = _flag('app_lock', false);
  late final Preference<LockAfter> lockAfter = _choice(
    'app_lock_after',
    LockAfter.values,
    LockAfter.atOnce,
  );

  /// The machine whose chats and agents are shown. Null for all of them.
  late final Preference<String?> machine = _text('machine');

  /// The agent of the last new chat, as `machine/agent`.
  late final Preference<String?> lastAgent = _text('last_agent');

  /// Chat details next to the chat, in large windows.
  late final Preference<bool> showDetails = _flag('show_details', false);

  /// Of recordings in chats.
  late final Preference<PlaySpeed> playSpeed = _choice(
    'play_speed',
    PlaySpeed.values,
    PlaySpeed.normal,
  );

  /// The user has gone through the first start, or skipped it.
  late final Preference<bool> isWelcomed = _flag('welcomed', false);

  /// The user has heard that the phone is a server: in the first start, or from
  /// the card above the chats when the app was set up before it could be one.
  late final Preference<bool> knowsServer = _flag('news.server', false);

  /// The user has closed the card above the chats that offers more to set up.
  late final Preference<bool> closedSuggestions = _flag(
    'chats.suggestionsClosed',
    false,
  );

  /// What that card offered last, by name, and for which agent. With it the card
  /// is there from the first frame on: one that comes while somebody reaches for
  /// a chat would put itself under their finger.
  late final Preference<String?> suggestions = _text('chats.suggestions');
  late final Preference<String?> suggestionsFor = _text('chats.suggestionsFor');

  /// When the user was asked to let the app work in the background, in
  /// milliseconds. Null when they were not, or may be asked again.
  late final Preference<String?> askedToStayOn = _text('boot.askedToStayOn');

  /// The phone itself could not turn the last voice note into text.
  late final Preference<bool> hasMissedVoice = _flag('missed_voice', false);

  /// Where the user was, and when they left.
  late final Preference<String?> lastPlace = _text('last_place');
  late final Preference<int> leftAt = Preference._(
    this,
    'left_at',
    0,
    (value) => value is int ? value : null,
    (value) => value,
  );

  /// Settings of features, by a name that begins with that of the feature.
  Preference<bool> flag(String name, {required bool or}) =>
      (_made[name] ??= _flag(name, or)) as Preference<bool>;
  Preference<String?> text(String name) =>
      (_made[name] ??= _text(name)) as Preference<String?>;

  Preference<bool> _flag(String name, bool or) => Preference._(
    this,
    name,
    or,
    (value) => value is bool ? value : null,
    (value) => value,
  );

  Preference<String?> _text(String name) => Preference._(
    this,
    name,
    null,
    (value) => value is String ? value : null,
    (value) => value,
  );

  Preference<E> _choice<E extends Enum>(String name, List<E> all, E or) =>
      Preference._(
        this,
        name,
        or,
        (value) => value is String ? all.asNameMap()[value] : null,
        (value) => value.name,
      );

  /// Reads the file if that was not possible before, and returns whether there
  /// is something new now. What was changed in the meantime stays.
  bool readAgain() {
    final file = _file;
    if (!_isUnread || file == null) return false;
    final values = _valuesIn(file);
    if (values == null) return false;
    _isUnread = false;
    for (final MapEntry(key: name, :value) in values.entries) {
      if (!_changed.contains(name)) _values[name] = value;
    }
    _changed.clear();
    for (final preference in [..._live]) {
      preference._readAgain();
    }
    return true;
  }

  /// Forgets all of it. Everything is as in a new app.
  void reset() {
    // Whatever is in the file is not wanted any more.
    _isUnread = false;
    for (final preference in [..._live]) {
      preference._reset();
    }
    _values.clear();
    _save();
  }

  /// Null when there is a file that cannot be read, which is so on an iPhone
  /// that nobody has unlocked since it was turned on.
  static Map<String, Object?>? _valuesIn(File file) {
    try {
      if (jsonDecode(utf8.decode(file.readAsBytesSync()))
          case final Map<String, Object?> values) {
        return values;
      }
    } on FileSystemException catch (error) {
      if (file.existsSync()) {
        _log.warning('Cannot read: ${error.message}');
        return null;
      }
    } on FormatException catch (error) {
      _log.warning('Damaged: ${error.message}');
    }
    return const {};
  }

  void _set(String name, Object? value) {
    if (_isUnread) _changed.add(name);
    if (value == null) {
      _values.remove(name);
    } else {
      _values[name] = value;
    }
    _save();
  }

  void _save() {
    _isDirty = true;
    _writing ??= _write().whenComplete(() => _writing = null);
  }

  /// Completes when everything is on disk, or cannot be written now. What could
  /// not be written before is tried again.
  Future<void> flush() async {
    if (_isDirty) _save();
    await _writing;
  }

  Future<void> _write() async {
    final file = _file;
    if (file == null) return;
    while (_isDirty) {
      // Several changes in a row become one.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      readAgain();
      if (_isUnread) return;
      _isDirty = false;
      final next = File('${file.path}.new');
      try {
        await file.parent.create(recursive: true);
        await next.writeAsString(jsonEncode(_values), flush: true);
        await next.rename(file.path);
      } on FileSystemException catch (error) {
        _log.warning('Cannot save: ${error.message}');
        // Goes along with the next change.
        _isDirty = true;
        return;
      }
    }
  }
}

/// One setting. Widgets show it with `watch`.
final class Preference<T> implements Live<T> {
  Preference._(this._all, this._name, this._or, this._read, this._write)
    : _live = LiveValue(_read(_all._values[_name]) ?? _or) {
    _all._live.add(this);
  }

  final Preferences _all;
  final String _name;
  final T _or;
  final T? Function(Object? value) _read;
  final Object? Function(T value) _write;
  final LiveValue<T> _live;

  @override
  T get value => _live.value;
  set value(T next) {
    if (next == _live.value) return;
    _live.value = next;
    _all._set(_name, next == _or ? null : _write(next));
  }

  void _reset() => _live.value = _or;
  void _readAgain() => _live.value = _read(_all._values[_name]) ?? _or;

  @override
  Stream<T> get changes => _live.changes;
}
