import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import 'compactor.dart';
import 'history.dart';
import 'refused_files.dart';
import 'refused_turns.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine.repair');

/// What can be left out of a conversation that a provider has refused.
///
/// A history that is refused once is refused for ever, so without this the chat
/// would be lost. Every method tells whether there is less in the next request
/// than in the last one; only then is it worth asking again.
final class RequestRepair {
  RequestRepair(this._turn, this._files, this._compactor);

  final Turn _turn;
  final RefusedFiles _files;
  final Compactor _compactor;
  bool _hasOmittedMedia = false;
  bool _hasDroppedReplay = false;
  bool _hasShortened = false;

  /// For a picture that nobody can read: which one it is, is not said.
  bool omitMedia() {
    if (_hasOmittedMedia) return false;
    _hasOmittedMedia = true;
    return omitAllMedia(_turn.kernel.store, _turn.sessionId);
  }

  static final RegExp _aboutPictures = RegExp(
    r'\b(?:images?|image_url|pictures?|vision|multimodal|media)\b',
    caseSensitive: false,
  );

  /// For a refusal in words we do not know. Left in, the pictures would make
  /// every later message of the chat fail as well.
  bool omitPicturesNamedIn(String message) =>
      _aboutPictures.hasMatch(message) && omitPictures();

  /// For a model that takes no pictures, or not so many.
  bool omitPictures() {
    final hadAny = omitRefusedPictures(_turn.kernel.store, _turn.sessionId);
    if (hadAny) {
      _log.info('The model refused pictures, so they are left out');
      _files.bringBack();
    }
    return hadAny;
  }

  /// The state of the provider is all in a history that can be left out without
  /// a loss for the user.
  bool dropReplay() {
    if (_hasDroppedReplay) return false;
    _hasDroppedReplay = true;
    final hadAny = forgetReplayOf(_turn.kernel.store, _turn.sessionId);
    if (hadAny) {
      _log.warning('The state of earlier answers was refused');
      _files.bringBack();
    }
    return hadAny;
  }

  /// For a refusal without a word about the reason: some servers answer so when
  /// a chat is too long.
  Future<bool> shortenOnGuess(LlmException error) async {
    if (_hasShortened || error.status != 400 || error.hasReason) return false;
    _hasShortened = true;
    final isShorter = await _compactor.makeRoomOnGuess(_turn);
    if (isShorter) _files.bringBack();
    return isShorter;
  }

  /// For a filter that minds an earlier request and not this one.
  bool leaveOutRefused() {
    final hadAny = leaveOutRefusedTurns(_turn.kernel.store, _turn.sessionId);
    if (hadAny) _log.info('Requests that were refused before are left out');
    return hadAny;
  }
}
