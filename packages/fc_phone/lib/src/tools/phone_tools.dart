import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../phone/ability.dart';
import '../phone/phone.dart';
import '../phone/phone_error.dart';
import 'phone_tool.dart';

final Logger _log = Logger('fc.phone.tools');

/// The tools of this phone, for the agents that live on it.
final class PhoneTools implements HostToolProvider {
  /// [media] is the store of the runtime, for the pictures models look at.
  /// [agentName] turns an agent id into the name the user knows. The cards are
  /// in the language [phrases] has at that moment.
  PhoneTools(
    this.phone, {
    required List<PhoneTool> tools,
    this._clock = const SystemClock(),
    this._zone = LocalZone.system,
    MediaService? Function()? media,
    this._agentName,
    this._phrases = inEnglish,
    this._onWanted,
  }) : _tools = List.unmodifiable(tools),
       _media = MediaShelf(media);

  final Phone phone;
  final List<PhoneTool> _tools;
  final Clock _clock;
  final LocalZone _zone;
  final MediaShelf _media;
  final String Function(String agentId)? _agentName;
  final PhrasesNow _phrases;

  /// Told what the user has to allow and could not be asked about.
  final void Function(PhoneAbility ability)? _onWanted;

  List<(PhoneTool, HostTool)>? _offered;
  StreamSubscription<void>? _phoneChanges;
  late final StreamController<void> _changes = StreamController.broadcast(
    onListen: _listen,
    onCancel: _unlisten,
  );
  bool _isClosed = false;

  /// Kept while somebody listens to [changes], because only then is it known
  /// when it is out of date.
  List<(PhoneTool, HostTool)> get _current =>
      _phoneChanges == null ? _offer() : _offered ??= _offer();

  List<(PhoneTool, HostTool)> _offer() => [
    for (final tool in _tools)
      if (tool.offer(phone) case final offer?) (tool, offer),
  ];

  @override
  List<HostTool> get tools => [for (final (_, offer) in _current) offer];

  @override
  Stream<void> get changes => _changes.stream;

  void _listen() {
    _offered = _offer();
    _phoneChanges = phone.changes.listen((_) => _refresh());
  }

  Future<void> _unlisten() async {
    final cancelled = _phoneChanges?.cancel();
    _phoneChanges = null;
    await cancelled;
  }

  void _refresh() {
    final before = _current;
    final after = _offer();
    const lists = ListEquality<String>();
    if (lists.equals(_signature(before), _signature(after))) return;
    _offered = after;
    _changes.add(null);
  }

  static List<String> _signature(List<(PhoneTool, HostTool)> offered) => [
    for (final (_, offer) in offered)
      '${offer.descriptor.name}|${offer.isAvailable}|'
          '${offer.unavailableReason}|${offer.note}|'
          '${offer.descriptor.isEager}|${offer.descriptor.needsForeground}|'
          '${offer.descriptor.description}|'
          '${canonicalJson(offer.descriptor.parameters)}',
  ];

  @override
  Future<ToolResult> run(HostToolCall call) async {
    if (_isClosed) return _refused('The app is closing.');
    final found = _current.firstWhereOrNull(
      (entry) => entry.$2.descriptor.name == call.name,
    );
    if (found == null) return _refused('This phone has no tool ${call.name}.');
    final (tool, offer) = found;
    if (!offer.isAvailable) {
      return _refused(
        offer.unavailableReason ?? '${call.name} is not available right now.',
      );
    }
    final context = call.context;
    try {
      context.cancel.throwIfCancelled();
      final request = _requestOf(call);
      final action = offer.actions[call.arguments['action']];
      if (action?.needsScreen ?? offer.descriptor.needsForeground) {
        request.needScreen(
          action == null
              ? call.name
              : '${call.name} ${call.arguments['action']}',
        );
      }
      return await tool.run(request);
    } on CancelledException {
      rethrow;
    } on PhoneToolError catch (error) {
      return ToolResult.error(error.message, wasExecuted: error.wasExecuted);
    } on PhoneUnavailable catch (error) {
      final wanted = error.toAllow;
      if (wanted == null || _onWanted == null) return _refused(error.message);
      _onWanted(wanted);
      return _refused('${error.message} $_howToAllow');
    } on PhoneFailed catch (error) {
      return ToolResult.error(error.message);
    } on Object catch (error, stack) {
      // Only the type: the message could hold text of the user.
      _log.severe('${call.name} failed: ${error.runtimeType}', null, stack);
      return ToolResult.error('${call.name} failed unexpectedly.');
    }
  }

  ToolRequest _requestOf(HostToolCall call) => ToolRequest(
    phone: phone,
    context: call.context,
    messenger: call.messenger,
    arguments: Arguments(call.arguments, _zone),
    clock: _clock,
    zone: _zone,
    media: _media,
    askedBy: _agentName?.call(call.context.agentId) ?? call.context.agentId,
    say: _phrases(),
  );

  @override
  Future<ToolActionSummary> describe(HostToolCall call) async {
    final found = _isClosed
        ? null
        : _current.firstWhereOrNull(
            (entry) => entry.$2.descriptor.name == call.name,
          );
    if (found == null) throw StateError('There is no tool ${call.name} here');
    try {
      return await found.$1.describe(_requestOf(call));
    } on PhoneToolError {
      // The call will be refused for it. The message could hold text of the
      // user, and what is thrown here is logged.
      throw StateError('The arguments of ${call.name} make no sense');
    }
  }

  @override
  Future<void> turnEnded(String turnId) async {
    for (final tool in _tools) {
      await tool.endTurn(turnId);
    }
  }

  @override
  Future<void> beginAnew() async => _operator?.beginAnew();

  late final OperatesScreen? _operator = _tools
      .whereType<OperatesScreen>()
      .firstOrNull;

  @override
  ScreenReach get screenReach => _operator?.reach ?? ScreenReach.nobody;

  @override
  Stream<ScreenReach> get screenReaches =>
      _operator?.reaches ?? const Stream.empty();

  @override
  Future<void> userAsked({required bool isWaiting}) async =>
      _operator?.userAsked(isWaiting: isWaiting);

  /// Said to a model, which may answer somebody who is far from the phone.
  static const String _howToAllow =
      'The phone now asks for it: the user got a notification, if they allow '
      'them. Answer in their language with exactly these numbered steps, and '
      'nothing technical: 1. Open FlutterClaw on your phone, for example by '
      'tapping its notification. 2. Allow what the phone asks. 3. Come back '
      'here and ask me again.';

  static ToolResult _refused(String reason) =>
      ToolResult.error(reason, wasExecuted: false);

  /// Releases what the tools keep. No tool runs afterwards.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await _unlisten();
    unawaited(_changes.close());
    for (final tool in _tools) {
      await tool.close();
    }
  }
}
