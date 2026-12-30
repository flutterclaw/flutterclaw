import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show ToolCallPart;

import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../../store/transcript_store.dart';
import '../pipeline/arguments.dart';
import '../pipeline/spill_store.dart';
import '../pipeline/untrusted.dart';
import 'address_finder.dart';
import 'command_requests.dart';
import 'given_addresses.dart';
import 'web_address.dart';

/// Goes through the rows of one session and tells apart which addresses of a
/// site somebody has given to the agent, and which it has written itself.
final class TranscriptReader {
  TranscriptReader(
    this._transcript,
    this._numbers,
    this._known,
    this._site,
    this._about, {
    required this.sessionId,
    required this.isOfUser,
    required this.toolOf,
  });

  final TranscriptStore _transcript;
  final AddressNumbers _numbers;
  final KnownSite _known;
  final String _site;

  /// What every text with an address of the site has in it.
  final String _about;

  final String sessionId;

  /// Whether the user writes here. What a subagent is told was written by a
  /// model.
  final bool isOfUser;
  final Tool? Function(String name) toolOf;

  void read(TranscriptRow row) {
    switch (row.role) {
      case 'assistant':
        for (final call in row.calls) {
          _readCall(row.place, call);
        }
      case 'tool':
        _readResult(row);
      case 'user':
        // The report of a subagent was written by a model.
        final isWritten =
            isOfUser &&
            !row.isHidden &&
            !(row.submissionId?.startsWith('subagent:') ?? false);
        if (!isWritten) return;
        if (!hasUnsureAuthor(row.apiText ?? '')) {
          _find(row.text, (url) => _give(url, isOfPeople: true));
        }
        for (final (_, text) in _partsOfOthers(row.apiText ?? '')) {
          _find(text, _give);
        }
    }
  }

  /// Looks again at the calls that had no result the last time.
  void readOpenCalls() {
    final open = _known.open.remove(sessionId);
    if (open == null) return;
    for (final (place, call) in open) {
      _readCall(place, call);
    }
  }

  /// Does nothing before there is a result: the call that is being decided about
  /// may be for an address that a subagent has just found.
  void _readCall(double place, ToolCallPart call) {
    final wasExecuted = _transcript.wasExecuted(sessionId, call.id, place);
    if (wasExecuted == null) {
      (_known.open[sessionId] ??= []).add((place, call));
      return;
    }
    _noteCall(call);
    final calls = _callsIn(call);
    if (wasExecuted && calls.length == 1) _noteOpened(calls.single);
  }

  /// An address the agent has written itself does not become a given one by
  /// coming back: from its own file, from a service that repeats what it was
  /// asked, or in the message of an error.
  void _noteCall(ToolCallPart call) {
    final arguments = decodeArguments(call.argumentsJson).arguments;
    for (final text in _textsIn(arguments)) {
      _find(text, _noteOwn);
      if (!text.contains('%')) continue;
      // One address can carry another one.
      try {
        _find(Uri.decodeComponent(text), _noteOwn);
      } on ArgumentError {
        // Not a code but a percent sign.
      }
    }
  }

  void _noteOwn(Uri url) {
    if (_addressHere(url) case final address?) {
      _known.addOwn(_numbers.ofEnds(address).last);
    }
  }

  void _readResult(TranscriptRow row) {
    if (_isGivenWhole.contains(row.toolName)) {
      _find(row.text, (url) => _giveUnlessOwn(url, isOfPeople: true));
      return;
    }
    if (row.toolName == 'read_file' &&
        !row.text.contains(untrustedOpening) &&
        _isOlderThanRun(row)) {
      _find(row.text, _noteInFile);
    }
    for (final (source, text) in _partsOfOthers(row.text)) {
      if (_repeatsItself.contains(source) ||
          source == 'read_file' && !_isUnchanged(row)) {
        continue;
      }
      // An index of the web is a witness of its own.
      final isWitness =
          source == 'web_search' && !text.contains('No results for "');
      _find(text, isWitness ? _give : _giveUnlessOwn);
    }
  }

  /// A server knows the addresses it was already asked for.
  void _noteOpened(_Call call) {
    final tool = toolOf(call.name);
    if (tool == null) return;
    for (final request in requestsIn(tool, call.arguments)) {
      if (request.address case final url?) _give(url);
    }
  }

  /// Whether what `read_file` brought is still what somebody else has written:
  /// a file of the user, or the rest of what a tool has brought.
  bool _isUnchanged(TranscriptRow row) {
    final path = switch (_callsOf(row)) {
      [final call] => call.arguments.str('path')?.trim() ?? '',
      _ => '',
    };
    final before = _transcript
        .callsBefore(sessionId, row.place)
        .expand(_callsIn);
    if (SpillStore.isSpillPath(path)) {
      final name = path.split('/').last;
      final source = before
          .where((call) => name.startsWith(SpillStore.nameOf(call.id)))
          .firstOrNull;
      return source != null && !_repeatsItself.contains(source.name);
    }
    return isInAttachments(path) &&
        !path.contains('..') &&
        !before.any(
          (call) =>
              _runsPrograms.contains(call.name) ||
              _changesFiles.contains(call.name) &&
                  canonicalJson(call.arguments)
                      .toLowerCase()
                      .contains(attachmentsFolder),
        );
  }

  /// Whether nothing in this conversation can have written the file that [row]
  /// shows.
  bool _isOlderThanRun(TranscriptRow row) {
    final name = switch (_callsOf(row)) {
      [final call] => call.arguments.str('path')?.trim().split('/').last ?? '',
      _ => '',
    };
    return name.isNotEmpty &&
        !_transcript
            .callsBefore(sessionId, row.place)
            .expand(_callsIn)
            .any(
              (call) =>
                  _runsPrograms.contains(call.name) ||
                  call.name == 'delegate_task' ||
                  _changesFiles.contains(call.name) &&
                      canonicalJson(call.arguments)
                          .toLowerCase()
                          .contains(name.toLowerCase()),
            );
  }

  void _noteInFile(Uri url) {
    if (_addressHere(url) case final address?) {
      final number = _numbers.ofEnds(address).last;
      if (!_known.isOwn(number)) _known.addInFile(number);
    }
  }

  void _find(String text, void Function(Uri url) found) =>
      findAddresses(text, found, about: _about);

  WebAddress? _addressHere(Uri url) {
    final address = WebAddress.of(url);
    return address?.site == _site ? address : null;
  }

  void _give(Uri url, {bool isOfPeople = false}) {
    if (_addressHere(url) case final address?) {
      _add(address, _numbers.ofEnds(address), isOfPeople: isOfPeople);
    }
  }

  void _giveUnlessOwn(Uri url, {bool isOfPeople = false}) {
    if (_addressHere(url) case final address?) {
      final numbers = _numbers.ofEnds(address);
      if (_known.isOwn(numbers.last)) return;
      _add(address, numbers, isOfPeople: isOfPeople);
    }
  }

  void _add(WebAddress address, List<int> numbers, {bool isOfPeople = false}) {
    if (_known.has(numbers.last) && !isOfPeople) return;
    _known
      ..add(numbers, isOfPeople: isOfPeople)
      ..add(_numbers.ofPages(address), isOfPeople: isOfPeople);
  }

  /// The calls whose results are in [row].
  List<_Call> _callsOf(TranscriptRow row) {
    final call = _transcript
        .callsBefore(sessionId, row.place)
        .where((call) => call.id == row.callId)
        .firstOrNull;
    return call == null ? const [] : _callsIn(call);
  }

  /// The calls in one call: `tool_call` can hold several.
  static List<_Call> _callsIn(ToolCallPart part) {
    final arguments = decodeArguments(part.argumentsJson).arguments ?? const {};
    if (part.name != 'tool_call') {
      return [(id: part.id, name: part.name, arguments: arguments)];
    }
    final calls = switch (arguments['calls']) {
      final List<Object?> list => [for (final item in list) ?asJsonMap(item)],
      final Map<Object?, Object?> one => [?asJsonMap(one)],
      _ => [arguments],
    };
    return [
      for (final (index, call) in calls.indexed)
        (
          id: calls.length == 1 ? part.id : '${part.id}-${index + 1}',
          name: call.str('name') ?? '',
          arguments: switch (call['arguments']) {
            final String text => decodeArguments(text).arguments ?? const {},
            final other => asJsonMap(other) ?? const {},
          },
        ),
    ];
  }

  static Iterable<String> _textsIn(Object? value) sync* {
    switch (value) {
      case final String text:
        yield text;
      case final List<Object?> list:
        for (final item in list) {
          yield* _textsIn(item);
        }
      case final Map<Object?, Object?> map:
        for (final item in map.values) {
          yield* _textsIn(item);
        }
    }
  }

  /// The parts of [text] that were marked as text of others, each with where it
  /// comes from.
  static Iterable<(String, String)> _partsOfOthers(String text) sync* {
    for (final match in _part.allMatches(text)) {
      yield (match[1]!, text.substring(match.end, _end(text, match.end)));
    }
  }

  static int _end(String text, int from) {
    final rest = _closing.allMatches(text, from);
    return rest.isEmpty ? text.length : rest.first.start;
  }

  static final RegExp _part = RegExp('$untrustedOpening"([^\n"]*)">');
  static final RegExp _closing = RegExp(untrustedClosing);

  /// Results the agent can word as it likes: its commands print what it wants,
  /// a picture is described the way it asks for, and other conversations and
  /// subagents repeat what models have said.
  static const Set<String> _repeatsItself = {
    'terminal',
    'process',
    'search_files',
    'session_search',
    'delegate_task',
    'vision_analyze',
  };

  /// Results without a mark that somebody else has written: an answer of the
  /// user, and a skill, which only the user can let in.
  static const Set<String> _isGivenWhole = {'clarify', 'skill_view'};

  static const Set<String> _runsPrograms = {'terminal', 'process'};
  static const Set<String> _changesFiles = {'write_file', 'patch'};
}

typedef _Call = ({String id, String name, JsonMap arguments});
