import '../../api/asks.dart';
import '../../api/chat.dart';
import '../../api/chat_handle.dart';
import '../../api/live.dart';
import '../../api/models.dart';
import '../../api/timeline.dart';
import 'chat_commands.dart';
import 'chat_settings.dart';
import 'hermes_chat.dart';
import 'rewrite_actions.dart';
import 'side_requests.dart';
import 'turn_actions.dart';
import 'whole_outputs.dart';

/// One opening of a [HermesChat].
final class HermesChatHandle implements ChatHandle {
  HermesChatHandle(this._chat, {required this._onClosed});

  final HermesChat _chat;
  final void Function() _onClosed;
  bool _isClosed = false;

  late final TurnActions _turns = TurnActions(_chat);
  late final RewriteActions _rewrites = RewriteActions(_chat, _turns);
  late final WholeOutputs _outputs = WholeOutputs(_chat);
  late final ChatSettings _settings = ChatSettings(_chat);
  late final ChatCommands _commands = ChatCommands(
    _chat,
    _turns,
    _rewrites,
    _settings,
  );

  @override
  Live<Timeline> get timeline => _chat.view.timeline;

  @override
  Live<ChatDetails> get details => _chat.view.details;

  @override
  Live<ChatMessage> get draft => _chat.view.draft;

  @override
  Live<List<String>> get suggestions => _chat.view.suggestions;

  @override
  void saveDraft(ChatMessage message) => _chat.saveDraft(message);

  @override
  set isVisible(bool value) {
    if (!_isClosed) _chat.setVisible(this, isVisible: value);
  }

  @override
  Future<void> loadOlder() => _chat.loadOlder();

  @override
  Future<void> readOutput(String stepId) => _outputs.read(stepId);

  @override
  void retry() => _chat.retry();

  @override
  String send(ChatMessage message, {SendMode mode = SendMode.now}) {
    final sent = _chat.say(message, mode: mode);
    // With a file it takes the way of a message, but is none.
    if (SideRequests.isIn(message.text)) {
      _chat.around.handovers.setCommand(sent.id);
    }
    _chat.saveDraft(const ChatMessage());
    return sent.id;
  }

  @override
  void setShared({required bool isShared}) =>
      _chat.setShared(isShared: isShared);

  @override
  void resend(String itemId) => _turns.resend(itemId);

  @override
  Future<ChatMessage?> takeBack(String itemId) => _turns.takeBack(itemId);

  @override
  Future<void> sendNow(String itemId) => _turns.sendNow(itemId);

  @override
  Future<void> stop() => _turns.stop();

  @override
  Future<void> goOn() => _turns.goOn();

  @override
  Future<void> edit(String itemId, ChatMessage message) =>
      _rewrites.edit(itemId, message);

  @override
  Future<void> regenerate() => _rewrites.regenerate();

  @override
  Future<ChatRef> branch(String itemId) => _rewrites.branch(itemId);

  @override
  Future<AskOutcome> decide(ApprovalAsk ask, ApprovalChoice choice) =>
      _chat.around.asks.decide(ask, choice);

  @override
  Future<AskOutcome> answer(
    QuestionAsk ask,
    Map<String, List<String>>? answers,
  ) => _chat.around.asks.answer(ask, answers);

  @override
  Future<void> setModel(ModelOption model) => _settings.setModel(model);

  @override
  void keepModel() => _settings.keepModel();

  @override
  Future<void> setEffort(String effort) => _settings.setEffort(effort);

  @override
  Future<void> compact() => _settings.compact();

  @override
  Future<List<CommandOption>> commands() => _commands.options();

  @override
  Future<CommandReply> run(String line) => _commands.run(line);

  @override
  void close() {
    if (_isClosed) return;
    _chat.setVisible(this, isVisible: false);
    _isClosed = true;
    _onClosed();
  }
}
