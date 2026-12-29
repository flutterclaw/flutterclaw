import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_whatsapp/version1.dart';
import 'package:logging/logging.dart';

final Logger _log = Logger('fc.daemon.whatsapp');

/// The link to WhatsApp that version 1 left in `<documents>/whatsapp-auth`,
/// until this phone has taken it over.
///
/// The directory has the keys in the clear, so it goes as soon as the link
/// works from the store of this version. Two marks in it say what became of it.
final class Version1WhatsApp {
  Version1WhatsApp({
    required String documents,
    required this._database,
    required this._key,
    required this._settings,
    required this._turnOn,
  }) : _documents = documents,
       _directory = Directory('$documents/whatsapp-auth');

  static const _takenMark = '.taken-over';
  static const _declinedMark = '.declined';

  final String _documents;
  final Directory _directory;

  /// Where the store of this version is.
  final String _database;

  /// Reads the key of that store.
  final Future<Uint8List> Function() _key;

  /// `channels.whatsapp` as it is now.
  final JsonMap? Function() _settings;

  /// Sets the channel up with these settings.
  final Future<void> Function(JsonMap settings) _turnOn;

  StreamSubscription<void>? _watching;
  final StreamController<void> _changes = StreamController.broadcast();

  /// Read once: nothing changes the files, and it is asked for often.
  late final String? _number = Version1Link.read(_directory)?.number;

  /// After [offer] may have become another one for a reason that no change of
  /// the channels tells of.
  Stream<void> get changes => _changes.stream;

  /// The number of the link that the owner can go on with. Null when there is
  /// none, when WhatsApp is set up here already, and after [decline].
  String? get offer =>
      _settings()?['account'] == null &&
          _directory.existsSync() &&
          !_has(_takenMark) &&
          !_has(_declinedMark)
      ? _number
      : null;

  /// Takes the keys over when the channel is set to their number, as the update
  /// from version 1 leaves it. To call before the store is opened.
  void bringOver(Uint8List key) {
    final account = _settings()?['account'];
    if (account == null || _has(_takenMark)) return;
    if (_number == account && _takeOver(key)) _mark(_takenMark);
  }

  /// The owner wants to go on with the link of version 1.
  Future<void> accept() async {
    final settings = await version1WhatsAppSettings(
      whatsAppDirectory: _directory.path,
      oldDirectory: '$_documents/flutterclaw',
    );
    if (settings == null || !_takeOver(await _key())) {
      throw const RuntimeRefusal(
        RefusalReason.notFound,
        detail: 'There is no link of version 1 to go on with.',
      );
    }
    // Until the settings are there it stays an offer, also if the app ends here.
    await _turnOn(settings);
    if (_changes.isClosed) return;
    if (_directory.existsSync()) _mark(_takenMark);
    // It may be connected by now.
    _changes.add(null);
  }

  /// To call after somebody else has deleted the directory.
  void lookAgain() => _changes.add(null);

  /// The owner does not want it. Its keys stay until they are deleted with the
  /// data of version 1.
  void decline() {
    if (!_directory.existsSync()) return;
    _mark(_declinedMark);
    _changes.add(null);
  }

  /// Deletes the directory once the link that was taken over is connected, which
  /// shows that nothing of it is needed any more.
  void follow(ChannelHub channels) {
    void look(Object? _) {
      final isConnected = channels.channels.any(
        (channel) => channel.id == 'whatsapp' && channel.state == 'connected',
      );
      if (isConnected && _has(_takenMark)) _discard();
    }

    _watching = channels.changes.listen(look);
    changes.listen(look);
    look(null);
  }

  Future<void> close() async {
    await _watching?.cancel();
    await _changes.close();
  }

  bool _takeOver(Uint8List key) {
    if (!takeOverVersion1(_directory, database: _database, key: key)) {
      return false;
    }
    _log.info('The link of version 1 was taken over');
    return true;
  }

  void _discard() {
    try {
      _directory.deleteSync(recursive: true);
    } on FileSystemException catch (error) {
      _log.warning(
        'The keys of version 1 stay: ${error.osError?.errorCode ?? 'unknown'}',
      );
    }
  }

  bool _has(String mark) => File('${_directory.path}/$mark').existsSync();

  void _mark(String mark) =>
      File('${_directory.path}/$mark').writeAsStringSync('', flush: true);
}
