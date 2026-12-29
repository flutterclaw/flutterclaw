import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import '../phone/app_pages.dart';
import '../phone/everyday.dart';
import '../phone/phone_error.dart';
import '../phone/pictures.dart';
import 'fake_control.dart';

final class FakePlayer implements Player {
  FakePlayer(this._control);

  final FakeControl _control;
  final List<({Uri source, String? title, String? artist})> played = [];
  final List<({String text, String? language})> spoken = [];
  final List<MediaKey> pressed = [];
  final List<Duration> sought = [];

  /// What plays. Null for nothing, or another app.
  SoundNow? current;

  /// How long everything is that is played.
  Duration? length = const Duration(minutes: 3);

  /// Null where the phone cannot tell.
  double? level = 0.5;

  @override
  Future<void> play(Uri source, {String? title, String? artist}) async {
    await _control.enter(
      'player.play',
      arguments: {'source': source},
      of: PhoneAbility.media,
    );
    played.add((source: source, title: title, artist: artist));
    current = SoundNow(isPlaying: true, title: title, length: length);
  }

  @override
  Future<void> speak(
    String text, {
    String? language,
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'player.speak',
      arguments: {'text': text, 'language': language},
      of: PhoneAbility.media,
      cancel: cancel,
    );
    spoken.add((text: text, language: language));
  }

  @override
  Future<void> press(MediaKey key) async {
    await _control.enter(
      'player.press',
      arguments: {'key': key},
      of: PhoneAbility.media,
    );
    pressed.add(key);
    switch (key) {
      case MediaKey.stop:
        current = null;
      case MediaKey.play || MediaKey.pause:
        _become(isPlaying: key == MediaKey.play);
      case _:
        break;
    }
  }

  @override
  Future<void> seek(Duration place) async {
    await _control.enter(
      'player.seek',
      arguments: {'place': place},
      of: PhoneAbility.media,
    );
    sought.add(place);
    _become(place: place);
  }

  void _become({bool? isPlaying, Duration? place}) {
    final now = current;
    if (now == null) return;
    current = SoundNow(
      isPlaying: isPlaying ?? now.isPlaying,
      title: now.title,
      place: place ?? now.place,
      length: now.length,
    );
  }

  @override
  Future<SoundNow?> now() async {
    await _control.enter('player.now', of: PhoneAbility.media);
    return current;
  }

  @override
  Future<double?> volume([double? value]) async {
    await _control.enter(
      'player.volume',
      arguments: {'value': value},
      of: PhoneAbility.media,
    );
    if (level != null && value != null) level = value;
    return level;
  }

  /// The volume of what the app itself plays.
  double ownLevel = 1;

  @override
  Future<double> ownVolume([double? value]) async {
    await _control.enter(
      'player.ownVolume',
      arguments: {'value': value},
      of: PhoneAbility.media,
    );
    return ownLevel = value ?? ownLevel;
  }
}

final class FakeDoors implements Doors {
  FakeDoors(this._control);

  final FakeControl _control;
  final List<Uri> opened = [];

  /// What was on the share sheet each time. The contents of the files are
  /// those of the moment the sheet was shown.
  final List<
    ({String? text, String? subject, List<String> paths, List<String> contents})
  >
  shared = [];
  final List<({String askedBy, String title, String body})> notices = [];

  /// What each of [notices] is about.
  final List<NoticeSubject?> subjects = [];
  int vibrations = 0;
  bool isTorchOn = false;

  /// Whether the user picks a target on the share sheet.
  bool userShares = true;

  /// Names and contents of what the user chooses. Empty closes the chooser.
  Map<String, List<int>> userFiles = {'notes.txt': utf8.encode('hello')};

  @override
  Future<void> open(Uri address) async {
    await _control.enter('doors.open', arguments: {'address': address});
    opened.add(address);
  }

  @override
  Future<bool> share({
    String? text,
    String? subject,
    List<String> paths = const [],
  }) async {
    await _control.enter(
      'doors.share',
      arguments: {'text': text, 'subject': ?subject, 'paths': paths},
    );
    shared.add((
      text: text,
      subject: subject,
      paths: paths,
      contents: [for (final path in paths) File(path).readAsStringSync()],
    ));
    return userShares;
  }

  @override
  Future<List<PhoneFile>> pickFiles({bool many = true}) async {
    await _control.enter('doors.pickFiles', arguments: {'many': many});
    final files = many ? userFiles.entries : userFiles.entries.take(1);
    return [
      for (final MapEntry(:key, :value) in files)
        _control.file(value, name: key, mimeType: 'application/octet-stream'),
    ];
  }

  @override
  Future<void> notify({
    required String askedBy,
    required String title,
    required String body,
    bool isSilent = false,
    NoticeSubject? about,
    bool isFromRoutine = false,
  }) async {
    await _control.enter('doors.notify', of: PhoneAbility.notices);
    notices.add((askedBy: askedBy, title: title, body: body));
    subjects.add(about);
  }

  @override
  Future<void> vibrate() async {
    await _control.enter('doors.vibrate');
    vibrations++;
  }

  @override
  Future<void> torch({required bool isOn}) async {
    await _control.enter('doors.torch', arguments: {'isOn': isOn});
    isTorchOn = isOn;
  }

  @override
  Set<SettingsPage> settingsPages = {...SettingsPage.values};

  @override
  bool opensFromAnywhere = false;

  final List<SettingsPage> openedSettings = [];

  @override
  Future<void> openSettings(SettingsPage page) async {
    await _control.enter('doors.openSettings', arguments: {'page': page});
    openedSettings.add(page);
  }
}

final class FakeApps implements Apps {
  FakeApps(this._control);

  final FakeControl _control;
  final List<PhoneApp> installed = [
    const PhoneApp(id: 'com.example.maps', name: 'Maps'),
    const PhoneApp(id: 'com.example.music', name: 'Music'),
  ];
  final List<String> opened = [];

  /// Shows an app that opens.
  void Function(String id)? onOpen;

  @override
  bool opensAlone = true;

  @override
  late final FakeAppPages? pages = FakeAppPages(_control);

  @override
  Future<List<PhoneApp>> list({bool isAll = false}) async {
    await _control.enter('apps.list', of: PhoneAbility.apps);
    return [
      for (final app in installed)
        if (isAll || app.hasIcon) app,
    ];
  }

  @override
  Future<void> open(String id) async {
    await _control.enter(
      'apps.open',
      arguments: {'id': id},
      of: PhoneAbility.apps,
    );
    if (!installed.any((app) => app.id == id)) {
      throw const PhoneFailed('That app is not installed.');
    }
    opened.add(id);
    onOpen?.call(id);
  }
}

final class FakeAppPages implements AppPages {
  FakeAppPages(this._control);

  final FakeControl _control;

  /// The app that opens for every intent. None does without it.
  AppTarget? target = const AppTarget(id: 'com.example.maps', name: 'Maps');
  final Map<String, List<AppPage>> declared = {};
  final List<AppIntent> started = [];

  @override
  Future<AppTarget?> targetOf(AppIntent intent) async {
    await _control.enter(
      'apps.targetOf',
      arguments: {'intent': intent},
      of: PhoneAbility.apps,
    );
    return target;
  }

  @override
  Future<void> start(AppIntent intent, {required AppTarget target}) async {
    await _control.enter(
      'apps.start',
      arguments: {'intent': intent, 'target': target},
      of: PhoneAbility.apps,
    );
    started.add(intent);
  }

  @override
  Future<List<AppPage>?> of(String appId) async {
    await _control.enter(
      'apps.pagesOf',
      arguments: {'appId': appId},
      of: PhoneAbility.apps,
    );
    return declared[appId];
  }
}

final class FakeShortcuts implements Shortcuts {
  FakeShortcuts(this._control);

  final FakeControl _control;

  /// What each shortcut answers, by its name.
  final Map<String, FutureOr<String?> Function(String? input)> made = {};
  final List<({String name, String? input})> runs = [];

  @override
  Future<String?> run(
    String name, {
    String? input,
    Duration timeout = const Duration(minutes: 1),
    CancelToken? cancel,
  }) async {
    await _control.enter(
      'shortcuts.run',
      arguments: {'name': name, 'input': input, 'timeout': timeout},
      of: PhoneAbility.shortcuts,
      cancel: cancel,
    );
    final shortcut = made[name];
    if (shortcut == null) throw PhoneFailed('No shortcut is named "$name".');
    runs.add((name: name, input: input));
    return shortcut(input);
  }
}
