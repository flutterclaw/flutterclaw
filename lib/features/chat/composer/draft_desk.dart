import 'dart:async';

import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/foundation.dart';

import '../../../app/state/joined_drafts.dart';

/// What the user writes in one chat: brings back what was not sent, keeps what is
/// written, and takes messages back to change them.
final class DraftDesk {
  /// [look] is how a file is shown while it waits, with the reason if it cannot
  /// be sent. [message] is there before anything that was saved. [onTouched] is
  /// called once, when the user begins to write, attaches or sends something.
  DraftDesk(
    this._handle, {
    required this.look,
    this.onTouched,
    ChatMessage? message,
    this.pause = const Duration(milliseconds: 400),
  }) {
    _put(message ?? _handle.draft.value);
    if (message != null && !message.isEmpty) _savesLater();
    controller.addListener(_onChange);
    // A draft can come from the disk a moment after the chat has opened.
    _drafts = _handle.draft.changes.listen((draft) {
      if (!_isTouched && editing.value == null) return _put(draft);
      // A picture that was lost with the app can arrive while the user writes.
      addFiles(draft.files.where((file) => !_files.containsKey(file.id)));
      _goOn();
    });
  }

  final ChatHandle _handle;
  FcAttachment Function(ChatFile file) look;
  final VoidCallback? onTouched;

  /// Between the last letter and the disk.
  final Duration pause;

  final FcComposerController controller = FcComposerController();

  /// The earlier message that is being changed.
  final ValueNotifier<UserMessage?> editing = ValueNotifier(null);

  final Map<String, ChatFile> _files = {};
  late final StreamSubscription<ChatMessage> _drafts;
  Timer? _saving;

  /// What the user had begun before they went on to change [editing].
  ChatMessage? _aside;

  /// Has left the composer, and is not with the chat yet.
  ChatMessage? _leaving;
  bool _isTouched = false;
  bool _isClosed = false;
  bool _isSending = false;
  bool _isPutting = false;
  late ({String text, List<String> ids}) _seen;

  /// What is in the composer now.
  ChatMessage get message => messageOf(controller.draft);

  /// [draft] with the files it stands for.
  ChatMessage messageOf(FcDraft draft) => ChatMessage(
    text: draft.text,
    files: [for (final attachment in draft.attachments) ?_files[attachment.id]],
  );

  /// Pictures and files that wait to be sent.
  List<ChatFile> get files => [
    for (final attachment in controller.attachments) ?_files[attachment.id],
  ];

  ChatFile? fileOf(String id) => _files[id];

  void addFiles(Iterable<ChatFile> files) {
    for (final file in files) {
      controller.attach(keep(file));
    }
  }

  /// Remembers [file] for when it is sent.
  FcAttachment keep(ChatFile file) {
    _files[file.id] = file;
    return look(file);
  }

  /// Judges the files again, because something else is possible now.
  void lookAgain() {
    for (final file in files) {
      controller.attach(look(file));
    }
  }

  /// Puts something that was not sent, or was taken back, above what the user has
  /// written in the meantime.
  void giveBack(ChatMessage message) {
    final all = message.followedBy(this.message);
    controller.draft = FcDraft(
      text: all.text,
      attachments: [for (final file in all.files) keep(file)],
    );
  }

  /// Puts [message] into the composer. What is there comes back later.
  void beginEditing(UserMessage message) {
    final isFirst = editing.value == null;
    if (isFirst) {
      flush();
      _aside = this.message;
    }
    editing.value = message;
    _put(ChatMessage(text: message.text, files: message.files));
    if (!isFirst && _isTouched) _save();
    controller.focus();
  }

  void endEditing() {
    if (editing.value == null) return;
    editing.value = null;
    _put(_aside ?? const ChatMessage());
    _aside = null;
    // Without a change the chat may know a newer draft than this one.
    if (_isTouched) _save();
  }

  /// To be called before something is sent. The chat forgets the draft with every
  /// message, also with one that did not come from the composer.
  void onSending() {
    _isSending = true;
    _touch();
  }

  /// To be called afterwards: what is left in the composer is still a draft.
  void onSent() {
    _isSending = false;
    _save();
  }

  /// Keeps [message] as the draft until [letGo], in case the app ends before it is
  /// sent.
  void hold(ChatMessage message) {
    if (_isClosed) return;
    _touch();
    _leaving = message;
    _save();
  }

  /// To be called just before what was held is sent.
  void letGo() => _leaving = null;

  /// Somebody else has added words to the draft that is in the composer: a talk
  /// that ended in the middle of a sentence, or an answer in a notification.
  void _goOn() {
    final now = controller.text.text;
    final next = _handle.draft.value.text;
    if (_isSending || _saving != null || editing.value != null) return;
    if (_leaving != null) return;
    if (next.length <= now.length || !next.startsWith(now)) return;
    _put(ChatMessage(text: next, files: files));
  }

  void _put(ChatMessage message) {
    _isPutting = true;
    controller.draft = FcDraft(
      text: message.text,
      attachments: [for (final file in message.files) keep(file)],
    );
    _isPutting = false;
    _seen = _look();
  }

  ({String text, List<String> ids}) _look() => (
    text: controller.text.text,
    ids: [for (final attachment in controller.attachments) attachment.id],
  );

  void _onChange() {
    if (_isPutting) return;
    final now = _look();
    if (now.text == _seen.text && listEquals(now.ids, _seen.ids)) return;
    _seen = now;
    _touch();
    _savesLater();
  }

  void _touch() {
    if (_isTouched) return;
    _isTouched = true;
    onTouched?.call();
  }

  void _savesLater() {
    _saving?.cancel();
    _saving = Timer(pause, _save);
  }

  void _save() {
    _saving?.cancel();
    _saving = null;
    final begun = switch (editing.value) {
      null => message,
      final earlier => _changesOf(
        earlier,
      ).followedBy(_aside ?? const ChatMessage()),
    };
    _handle.saveDraft(_leaving?.followedBy(begun) ?? begun);
  }

  /// What the user has written instead of [earlier]. Should they not come back to
  /// it, it is a draft like any other, and sending that removes nothing.
  ChatMessage _changesOf(UserMessage earlier) {
    // The files of the earlier message are with the machine.
    final known = {for (final file in earlier.files) file.id};
    final now = message;
    final added = [
      for (final file in now.files)
        if (!known.contains(file.id)) file,
    ];
    return now.text == earlier.text && added.isEmpty
        ? const ChatMessage()
        : ChatMessage(text: now.text, files: added);
  }

  /// Saves at once what is not saved yet. For when the user goes somewhere else.
  void flush() {
    if (_saving != null) _save();
  }

  void close() {
    _isClosed = true;
    // It is sent without the composer now, and must not be there twice when the
    // user comes back.
    if (_leaving != null) {
      _leaving = null;
      _save();
    }
    flush();
    unawaited(_drafts.cancel());
    controller
      ..removeListener(_onChange)
      ..dispose();
    editing.dispose();
  }
}
