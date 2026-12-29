import 'package:flutter/widgets.dart';

/// The words of the chat components, in the language of the app.
///
/// Counted and timed texts are functions, so that the app can answer with an
/// ICU message that has the right plural and word order.
@immutable
final class FcChatStrings {
  const FcChatStrings({
    this.you = 'You',
    this.replied = _replied,
    this.elapsed = _elapsed,
    this.workedFor = _workedFor,
    this.stopped = 'Stopped',
    this.thinking = 'Thinking',
    this.thoughtFor = _thoughtFor,
    this.details = 'Details',
    this.input = 'Input',
    this.output = 'Output',
    this.noOutput = 'No output',
    this.showAll = 'Show all',
    this.showLess = 'Show less',
    this.code = 'Code',
    this.addedLines = _addedLines,
    this.removedLines = _removedLines,
    this.stepRunning = 'Running',
    this.stepFailed = 'Failed',
    this.stepSkipped = 'Not run',
    this.together = 'At the same time',
    this.waiting = 'Waiting to send',
    this.sending = 'Sending',
    this.notSent = 'Not sent',
    this.maybeSent = 'May not have arrived',
    this.edited = 'Edited',
    this.retry = 'Try again',
    this.sendAgain = 'Send again',
    this.retryIn = _retryIn,
    this.edit = 'Edit',
    this.discard = 'Discard',
    this.messageActions = 'Message actions',
    this.selectText = 'Select text',
    this.newMessages = _newMessages,
    this.unread = 'New',
    this.position = _position,
    this.dontAllow = "Don't allow",
    this.allowOnce = 'Allow once',
    this.moreOptions = 'More options',
    this.fewerOptions = 'Fewer options',
    this.canUndo = 'Can be undone',
    this.cannotUndo = "Can't be undone",
    this.undoUnknown = "Can't tell whether this can be undone",
    this.askAgain = 'Ask it to try again',
    this.to = _to,
    this.settings = 'Settings',
    this.reconnect = 'Reconnect',
    this.expiresIn = _expiresIn,
    this.pickSeveral = 'Pick all that apply',
    this.other = 'Other',
    this.otherHint = 'Type your answer',
    this.answered = _answered,
    this.sendAnswers = 'Send answers',
    this.sendAnswer = 'Send answer',
    this.skip = 'Skip',
    this.add = 'Add',
    this.send = 'Send',
    this.sendSteers = 'Sends without stopping the reply',
    this.stop = 'Stop',
    this.talk = 'Talk',
    this.dictate = 'Dictate',
    this.stopDictating = 'Stop dictating',
    this.steerNow = 'Steer now',
    this.sendAfterThis = 'Send after this',
    this.suggestions = 'Suggestions',
    this.pastedText = 'Pasted text',
    this.queued = _queued,
    this.queuePaused = 'Paused',
    this.resume = 'Resume',
    this.sendNow = 'Send now',
    this.steer = 'Steer',
    this.close = 'Close',
    this.share = 'Share',
    this.image = 'Image',
    this.imageOf = _imageOf,
    this.table = 'Table',
    this.message = 'Message',
    this.play = 'Play',
    this.pause = 'Pause',
    this.speed = 'Speed',
    this.speedOf = _speedOf,
    this.placeOf = _placeOf,
    this.listening = 'Listening',
    this.speaking = 'Speaking',
    this.muted = 'Muted',
    this.connecting = 'Connecting',
    this.mute = 'Mute',
    this.unmute = 'Unmute',
    this.speaker = 'Speaker',
    this.captions = 'Captions',
    this.keyboard = 'Keyboard',
    this.minimize = 'Minimize',
    this.end = 'End',
    this.checked = 'Done',
    this.unchecked = 'Not done',
    this.openLink = 'Open link',
    this.linkLeadsTo = _linkLeadsTo,
    this.copyLink = 'Copy link',
    this.loadImage = 'Load',
    this.loadImages = 'Load all',
    this.imagesFrom = _imagesFrom,
    this.missingImage = "This image can't be shown",
    this.formula = 'Formula',
    this.note = 'Note',
    this.tip = 'Tip',
    this.important = 'Important',
    this.warning = 'Warning',
    this.caution = 'Caution',
  });

  static String _speedOf(double speed) =>
      '${speed == speed.roundToDouble() ? speed.round() : speed}×';

  static String _placeOf(Duration place, Duration length) =>
      '${_elapsed(place)} of ${_elapsed(length)}';

  static String _linkLeadsTo(String place) => 'This link leads to $place';

  static String _replied(String agent) => '$agent replied';

  static String _elapsed(Duration time) {
    final seconds = time.inSeconds;
    if (seconds < 60) return '$seconds s';
    if (seconds < 3600) {
      final rest = seconds % 60;
      return rest == 0
          ? '${seconds ~/ 60} min'
          : '${seconds ~/ 60} min $rest s';
    }
    final minutes = seconds ~/ 60 % 60;
    return minutes == 0
        ? '${seconds ~/ 3600} h'
        : '${seconds ~/ 3600} h $minutes min';
  }

  static String _steps(int steps) => steps == 1 ? '1 step' : '$steps steps';

  static String _workedFor(Duration time, int steps) =>
      'Worked for ${_elapsed(time)} · ${_steps(steps)}';

  static String _thoughtFor(Duration time) => 'Thought for ${_elapsed(time)}';

  static String _addedLines(int lines) =>
      lines == 1 ? '1 line added' : '$lines lines added';

  static String _removedLines(int lines) =>
      lines == 1 ? '1 line removed' : '$lines lines removed';

  static String _retryIn(Duration time) => 'Trying again in ${_elapsed(time)}';

  static String _newMessages(int count) =>
      count == 1 ? '1 new message' : '$count new messages';

  static String _position(int index, int count) => '$index of $count';

  static String _to(String receivers) => 'To $receivers';

  static String _expiresIn(Duration time) => 'Expires in ${_elapsed(time)}';

  static String _answered(int done, int count) => '$done of $count answered';

  static String _queued(int count) => '$count queued';

  static String _imagesFrom(int count) => '$count images';
  static String _imageOf(int index, int count) => 'Image $index of $count';

  /// Said before what the user wrote, for screen readers.
  final String you;

  /// Announced once when a reply is complete.
  final String Function(String agent) replied;

  /// A short duration: "12 s", "3 min 5 s".
  final String Function(Duration time) elapsed;

  /// The line that work folds into. The number of steps may be 0.
  final String Function(Duration time, int steps) workedFor;

  /// Below a reply that the user stopped.
  final String stopped;

  /// Title of thinking that is still going on.
  final String thinking;
  final String Function(Duration time) thoughtFor;

  final String details;
  final String input;
  final String output;
  final String noOutput;
  final String showAll;
  final String showLess;

  /// Title of a code block without a known language.
  final String code;
  final String Function(int lines) addedLines;
  final String Function(int lines) removedLines;

  final String stepRunning;
  final String stepFailed;
  final String stepSkipped;

  /// Above steps that ran in parallel.
  final String together;

  /// A message in the outbox: the machine is not reachable.
  final String waiting;
  final String sending;
  final String notSent;

  /// The connection broke before the machine confirmed.
  final String maybeSent;
  final String edited;
  final String retry;

  /// For a message of which nobody knows whether it has arrived.
  final String sendAgain;
  final String Function(Duration time) retryIn;
  final String edit;
  final String discard;

  /// The button that opens what a long press opens.
  final String messageActions;

  /// Lets the user select parts of a message with a finger.
  final String selectText;
  final String Function(int count) newMessages;

  /// The line above the first unread message.
  final String unread;

  /// Of several cards that wait: "1 of 3".
  final String Function(int index, int count) position;

  final String dontAllow;
  final String allowOnce;
  final String moreOptions;
  final String fewerOptions;
  final String canUndo;
  final String cannotUndo;
  final String undoUnknown;
  final String askAgain;

  /// Above a message that waits for approval: "To Ana · WhatsApp".
  final String Function(String receivers) to;

  /// Opens the settings of the system, where an ability was refused.
  final String settings;
  final String reconnect;
  final String Function(Duration time) expiresIn;

  final String pickSeveral;
  final String other;
  final String otherHint;
  final String Function(int done, int count) answered;
  final String sendAnswers;
  final String sendAnswer;
  final String skip;

  /// The plus button of the composer.
  final String add;
  final String send;

  /// What the send button does while the agent works, for screen readers.
  final String sendSteers;
  final String stop;
  final String talk;
  final String dictate;
  final String stopDictating;
  final String steerNow;
  final String sendAfterThis;

  /// The list of commands and mentions above the composer.
  final String suggestions;

  /// Name of the chip that a long paste becomes.
  final String pastedText;
  final String Function(int count) queued;
  final String queuePaused;
  final String resume;
  final String sendNow;
  final String steer;
  final String close;
  final String share;

  final String image;
  final String Function(int index, int count) imageOf;
  final String table;

  /// Of something without text, like a queued picture.
  final String message;

  // A recording.
  final String play;
  final String pause;
  final String speed;

  /// "1.5×".
  final String Function(double speed) speedOf;

  /// "4 s of 14 s", for screen readers.
  final String Function(Duration place, Duration length) placeOf;

  final String listening;
  final String speaking;
  final String muted;
  final String connecting;
  final String mute;
  final String unmute;
  final String speaker;
  final String captions;
  final String keyboard;
  final String minimize;
  final String end;

  /// State of an entry of a task list, for screen readers.
  final String checked;
  final String unchecked;
  final String openLink;

  /// Asks when the words of a link name another place than it leads to.
  final String Function(String place) linkLeadsTo;
  final String copyLink;

  /// On a picture from the internet, which is not loaded without a tap.
  final String loadImage;
  final String loadImages;
  final String Function(int count) imagesFrom;
  final String missingImage;

  /// What a screen reader says for a formula that has no spoken form.
  final String formula;

  // Titles of the notes that GitHub's Markdown knows.
  final String note;
  final String tip;
  final String important;
  final String warning;
  final String caution;
}

/// Makes [FcChatStrings] available below. The app puts it around its pages.
class FcChatStringsScope extends InheritedWidget {
  const FcChatStringsScope({
    required this.strings,
    required super.child,
    super.key,
  });

  final FcChatStrings strings;

  @override
  bool updateShouldNotify(FcChatStringsScope oldWidget) =>
      strings != oldWidget.strings;
}

extension FcChatStringsContext on BuildContext {
  /// The words of the chat components, in English without a scope.
  FcChatStrings get chatStrings =>
      dependOnInheritedWidgetOfExactType<FcChatStringsScope>()?.strings ??
      const FcChatStrings();
}
