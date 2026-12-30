import 'dart:io' show FileSystemException;

import 'package:fc_client/fc_client.dart' show ChatRef, phoneMachineId;
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../../host/notices/notice_load.dart';
import '../camera/temp_files.dart';
import '../outside/file_picking.dart';
import '../outside/file_types.dart';
import '../outside/handed_files.dart';
import '../outside/links.dart';
import '../outside/share_sheet.dart';
import '../permissions/guard.dart';
import 'on_screen.dart';
import 'opening_reach.dart';

/// What opens or shows something for an agent.
final class PhoneDoors implements Doors {
  PhoneDoors(
    this._native, {
    required this._files,
    required this._sheet,
    required this._pickers,
    required this._isAndroid,
    required this._reach,
    required this._showsContent,
    required this._agentOf,
    required this._hiddenText,
    this._open = openWithSystem,
  });

  final Native _native;
  final TemporaryFiles _files;

  /// The same as the one of the app, because only one can be open.
  final ShareSheet _sheet;
  final SystemPickers _pickers;
  final bool _isAndroid;
  final OpeningReach _reach;

  /// Whether notices may say what they are about.
  final bool Function() _showsContent;

  /// How the agent with a name looks, or null when there is none.
  final NoticeAgent? Function(String name) _agentOf;

  /// Says that there is news from an agent, and nothing more.
  final String Function(String agent) _hiddenText;
  final OpenAddress _open;
  int _notices = 0;

  /// With more than fifty Android shows none of the app any more, not even a
  /// question of an agent.
  static const int _mostNotices = 8;

  /// Addresses that lead into the app itself, or that a browser would keep a
  /// page from opening.
  static const _closed = {
    'flutterclaw',
    'oc-pair',
    'file',
    'content',
    'intent',
    'android-app',
    'javascript',
    'data',
    'blob',
    'about',
  };

  @override
  Future<void> open(Uri address) => guard('open this address', () async {
    if (address.scheme.isEmpty || _closed.contains(address.scheme)) {
      throw const PhoneFailed('Such an address cannot be opened.');
    }
    requireScreen(_reach.isOpen, 'open something');
    if (await _opened(address)) return;
    throw const PhoneUnavailable(
      Obstacle.unsupported,
      'There is no app on this phone that opens this address.',
    );
  });

  /// The plugin opens from the window of the app, which may be gone by now.
  Future<bool> _opened(Uri address) async {
    if (_reach.isOnScreen()) return _open(address);
    try {
      await _native.screen.openAddress(address);
      return true;
    } on NativeException catch (error) {
      if (error.code == NativeErrorCode.notFound) return false;
      rethrow;
    }
  }

  @override
  bool get opensFromAnywhere => _reach.isAnywhere;

  @override
  Future<bool> share({
    String? text,
    String? subject,
    List<String> paths = const [],
  }) => guard('share this', () async {
    requireScreen(_reach.isOnScreen(), 'share something');
    if ((text ?? '').isEmpty && paths.isEmpty) {
      throw const PhoneFailed('There is nothing to share.');
    }
    if (_sheet.isOpen) throw _isBusy;
    try {
      return await _sheet.show(
        text: text,
        subject: subject,
        paths: await _sheet.copies(paths),
      );
    } on ShareSheetOpen {
      throw _isBusy;
    } on FileSystemException {
      throw const PhoneFailed(
        'One of the files does not exist or is not a plain file.',
      );
    }
  });

  static const _isBusy = PhoneUnavailable(
    Obstacle.busy,
    'The user is choosing something already. Try again later.',
  );

  @override
  Future<List<PhoneFile>> pickFiles({bool many = true}) =>
      guard('let the user choose files', () async {
        requireScreen(_reach.isOnScreen(), 'let the user choose files');
        try {
          return [
            for (final chosen in await _pickers.files(several: many))
              PhoneFile(
                path: await _files.adopt(chosen.path, chosen.name),
                name: chosen.name,
                mimeType: chosen.mimeType ?? mimeTypeOf(chosen.name),
              ),
          ];
        } on PlatformException catch (error) {
          if (error.code == 'already_active') throw _isBusy;
          rethrow;
        }
      });

  @override
  Future<void> notify({
    required String askedBy,
    required String title,
    required String body,
    bool isSilent = false,
    NoticeSubject? about,
    bool isFromRoutine = false,
  }) => guard('show a notification', () async {
    if (await _native.notices.permission() != NoticePermission.granted) {
      throw const PhoneUnavailable(
        Obstacle.notAllowed,
        'The user does not allow notifications. They can change that in the '
        'settings of the phone, under FlutterClaw.',
      );
    }
    final agent = _agentOf(askedBy);
    final hidden = _hiddenText(askedBy);
    final shown = _showsContent();
    await _native.notices.show(
      NoticeSpec(
        id: 'agent:${_notices++ % _mostNotices}',
        // What an agent has to say, and no progress of its work. The user can
        // switch off each topic by itself.
        topic: isFromRoutine ? NoticeTopic.routines : NoticeTopic.replies,
        threadId: 'agent:$askedBy',
        agent: agent,
        // With an agent, the system puts its name above everything.
        title: !shown
            ? askedBy
            : agent == null
            ? '$askedBy: $title'
            : title,
        body: shown ? body : hidden,
        hiddenText: hidden,
        buttons: const [],
        payload: _loadFor(about),
        // In the app the user sees it arrive, so it makes no sound then.
        isSilent: isSilent || _reach.isOnScreen(),
        atMillis: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  });

  /// What a tap on a notice about [subject] opens.
  static String _loadFor(NoticeSubject? subject) {
    if (subject == null) return '';
    final chat = ChatRef(
      machineId: phoneMachineId,
      agentId: subject.agentId,
      chatId: subject.sessionId,
    );
    return NoticeLoad(place: NoticeLoad.placeOfChat(chat), chat: chat).encode();
  }

  @override
  Future<void> vibrate() => guard('vibrate', _native.device.vibrate);

  @override
  Future<void> torch({required bool isOn}) =>
      guard('switch the light', () => _native.device.setTorch(isOn));

  /// iOS opens only the pages of the app itself.
  @override
  Set<SettingsPage> get settingsPages => _isAndroid
      ? SettingsPage.values.toSet()
      : const {SettingsPage.app, SettingsPage.notifications};

  @override
  Future<void> openSettings(SettingsPage page) =>
      guard('open this page of the settings', () {
        requireScreen(_reach.isOpen, 'open the settings');
        if (!settingsPages.contains(page)) {
          throw PhoneUnavailable(
            Obstacle.unsupported,
            'This phone cannot open the page ${page.name} of its settings.',
          );
        }
        return _native.system.openSettings(switch (page) {
          SettingsPage.app => NativeSettingsPage.app,
          SettingsPage.notifications => NativeSettingsPage.notifications,
          SettingsPage.battery => NativeSettingsPage.battery,
          SettingsPage.wifi => NativeSettingsPage.wifi,
          SettingsPage.bluetooth => NativeSettingsPage.bluetooth,
          SettingsPage.location => NativeSettingsPage.location,
          SettingsPage.display => NativeSettingsPage.display,
          SettingsPage.sound => NativeSettingsPage.sound,
          SettingsPage.aboveOthers => NativeSettingsPage.aboveOthers,
        });
      });
}
