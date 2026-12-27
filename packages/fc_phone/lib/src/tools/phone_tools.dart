import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../phone/phone.dart';
import '../phone/phone_error.dart';
import 'phone_tool.dart';

final Logger _log = Logger('fc.phone.tools');

/// The tools of this phone, for the agents that live on it.
final class PhoneTools implements HostToolProvider {
  /// [media] is the store of the runtime, for the pictures models look at.
  /// [agentName] turns an agent id into the name the user knows.
  PhoneTools(
    this.phone, {
    required List<PhoneTool> tools,
    this._clock = const SystemClock(),
    this._zone = LocalZone.system,
    MediaService? Function()? media,
    this._agentName,
  }) : _tools = List.unmodifiable(tools),
       _media = MediaShelf(media);

  final Phone phone;
  final List<PhoneTool> _tools;
  final Clock _clock;
  final LocalZone _zone;
  final MediaShelf _media;
  final String Function(String agentId)? _agentName;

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
          '${offer.unavailableReason}|${offer.descriptor.description}|'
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
      final request = ToolRequest(
        phone: phone,
        context: context,
        arguments: Arguments(call.arguments, _zone),
        clock: _clock,
        zone: _zone,
        media: _media,
        askedBy: _agentName?.call(context.agentId) ?? context.agentId,
      );
      if (offer.descriptor.needsForeground) request.needScreen(call.name);
      return await tool.run(request);
    } on CancelledException {
      rethrow;
    } on PhoneToolError catch (error) {
      return ToolResult.error(error.message, wasExecuted: error.wasExecuted);
    } on PhoneUnavailable catch (error) {
      return _refused(error.message);
    } on PhoneFailed catch (error) {
      return ToolResult.error(error.message);
    } on Object catch (error, stack) {
      // Only the type: the message could hold text of the user.
      _log.severe('${call.name} failed: ${error.runtimeType}', null, stack);
      return ToolResult.error('${call.name} failed unexpectedly.');
    }
  }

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
