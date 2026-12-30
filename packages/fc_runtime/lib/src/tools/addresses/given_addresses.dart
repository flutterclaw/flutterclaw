import 'dart:collection';

import 'package:fc_llm/fc_llm.dart' show ToolCallPart;

import '../../api/cron.dart';
import '../../api/tool.dart';
import '../../kernel/kernel.dart';
import '../net/host_name.dart';
import '../tool_traits.dart' show OpensAddresses, RunsShellCommands;
import 'address_finder.dart';
import 'command_requests.dart';
import 'noted_calls.dart';
import 'transcript_reader.dart';
import 'web_address.dart';

/// Which web addresses somebody has given to the agent in a conversation: the
/// user in a message, a file or the task of a routine, or others in what a tool
/// has brought. Whoever wrote such an address knew it already, so it tells
/// nobody anything the agent knows.
///
/// It is read from the stored conversation, which has everything that was said
/// also after the process ended or a summary took its place. That happens site
/// by site, when an address there is asked about for the first time, and later
/// only what is new is read. What is kept are numbers, for the sites and the
/// conversations used last.
///
/// A subagent and the conversation it works for are one: they hand each other
/// tasks and reports, which a model writes and which therefore give nothing.
final class GivenAddresses {
  GivenAddresses(this._kernel, this._toolsOf);

  static const int _maxConversations = 4;
  static const int _maxSites = 100;
  static const int _rowsAtOnce = 100;

  final Kernel _kernel;

  /// The tools of an agent by their names.
  final Map<String, Tool> Function(String agentId) _toolsOf;

  final AddressNumbers _numbers = AddressNumbers();

  /// Sites by the session the user sees. What was used last is at the end.
  final LinkedHashMap<String, LinkedHashMap<String, KnownSite>> _conversations =
      LinkedHashMap();

  /// How much of the text of [address] was given: all of it, a page above it,
  /// or nothing.
  int givenLength(String sessionId, WebAddress address) {
    final id = _conversationOf(sessionId);
    final site = _upToDate(id, address);
    final ends = _numbers.ofEnds(address);
    if (site.has(ends.last) ||
        // A page can read what is behind the `#`.
        !address.text.contains('#') &&
            _numbers.ofPages(address).any(site.has)) {
      return address.text.length;
    }
    final prompt = _ofPrompt(id);
    if (prompt.contains(ends.last)) return address.text.length;
    for (var i = ends.length - 2; i >= 0; i--) {
      if (site.has(ends[i]) || prompt.contains(ends[i])) {
        return address.ends[i];
      }
    }
    return 0;
  }

  /// Whether somebody has written all of [url].
  bool isGiven(String sessionId, Uri url) => switch (WebAddress.of(url)) {
    final address? => givenLength(sessionId, address) == address.text.length,
    null => false,
  };

  /// Whether [url] stands in a file of the agent that it has read in this
  /// conversation, as it was before. The agent may have written it on another
  /// day, so this counts only where nothing strange was read.
  bool isInOwnFile(String sessionId, Uri url) => switch (WebAddress.of(url)) {
    final address? => _upToDate(
      _conversationOf(sessionId),
      address,
    ).isInFile(_numbers.ofEnds(address).last),
    null => false,
  };

  /// Whether the user has given the agent [url]: in what they write here, in what
  /// it reads at the beginning, or in a skill. Links on pages do not count.
  bool isOfUser(String sessionId, Uri url) {
    final address = WebAddress.of(url);
    if (address == null) return false;
    final id = _conversationOf(sessionId);
    final site = _upToDate(id, address);
    final end = _numbers.ofEnds(address).last;
    return site.isOfPeople(end) ||
        !address.text.contains('#') &&
            _numbers.ofPages(address).any(site.isOfPeople) ||
        _ofPrompt(id).contains(end);
  }

  /// What the agent has opened in [sessionId] itself in calls that stand [before]
  /// a place there, whoever came up with the addresses.
  Iterable<Uri> openedIn(String sessionId, {required double before}) sync* {
    final store = _kernel.store;
    final agentId = store.sessions.find(sessionId)?.agentId;
    if (agentId == null) return;
    final tools = _toolsOf(agentId);
    final names = {
      for (final MapEntry(:key, :value) in tools.entries)
        if (value is OpensAddresses || value is RunsShellCommands) key,
      'tool_call',
    };
    for (final (place, part) in store.transcript.callsOf(sessionId, names)) {
      if (place >= before) return;
      final wasExecuted = store.transcript.wasExecuted(
        sessionId,
        part.id,
        place,
      );
      if (!(wasExecuted ?? false)) continue;
      for (final call in callsIn(part)) {
        if (tools[call.name] case final tool?) {
          yield* requestsIn(
            tool,
            call.arguments,
          ).map((request) => request.address).nonNulls;
        }
      }
    }
  }

  /// Whether the user has written [words] in this conversation, one after the
  /// other.
  bool isSaid(String sessionId, String words) =>
      _kernel.store.transcript.isSaid(_conversationOf(sessionId), words);

  void forget(String sessionId) => _conversations.remove(sessionId);

  String _conversationOf(String sessionId) =>
      _kernel.store.subagents.rootOf(sessionId);

  /// What the agent reads at the beginning of each conversation: who it is, its
  /// memory and its skills. Nothing gets there without the user, once text of
  /// strangers was seen. The same goes for the page that a routine watches.
  Set<int> _ofPrompt(String sessionId) {
    final numbers = <int>{};
    if (_watchedPage(sessionId) case final page?) {
      numbers.addAll(_numbers.ofEnds(page));
    }
    final system = _kernel.store.sessions.frame(sessionId).system;
    for (final text in [?system?.stable, ?system?.context]) {
      findAddresses(text, (url) {
        if (WebAddress.of(url) case final address?) {
          numbers.addAll(_numbers.ofEnds(address));
        }
      });
    }
    return numbers;
  }

  /// The page for whose changes the routine behind [sessionId] waits.
  WebAddress? _watchedPage(String sessionId) {
    final cron = _kernel.store.cron;
    final jobId = cron.jobOf(sessionId);
    return switch (jobId == null ? null : cron.find(jobId)?.schedule) {
      RunWhen(trigger: PageChanged(:final url)) => WebAddress.of(url),
      _ => null,
    };
  }

  KnownSite _upToDate(String id, WebAddress address) {
    final sites = _lastUsed(
      _conversations,
      id,
      _maxConversations,
      LinkedHashMap<String, KnownSite>.new,
    );
    final site = _lastUsed(sites, address.site, _maxSites, KnownSite.new);
    final store = _kernel.store;
    final agentId = store.sessions.find(id)?.agentId ?? '';
    late final tools = _toolsOf(agentId);
    final about = _partToSearch(address.site);
    for (final sessionId in {
      id,
      for (final row in store.subagents.below(id)) row.sessionId,
    }) {
      final reader = TranscriptReader(
        store.transcript,
        _numbers,
        site,
        address.site,
        about,
        sessionId: sessionId,
        isOfUser: sessionId == id,
        toolOf: (name) => tools[name],
      );
      final last = store.transcript.lastPlace(sessionId);
      reader.readOpenCalls();
      var place = site.places[sessionId] ?? 0;
      while (place < last) {
        final rows = store.transcript.mentioning(
          about,
          sessionId,
          after: place,
          upTo: last,
          limit: _rowsAtOnce,
        );
        rows.forEach(reader.read);
        place = rows.length < _rowsAtOnce ? last : rows.last.place;
      }
      site.places[sessionId] = last;
    }
    return site;
  }

  /// What every text with an address of [site] has in it, however it is spelled.
  static String _partToSearch(String site) {
    final host = site.replaceFirst(RegExp(r':\d+$'), '');
    // One with colons has many spellings.
    if (host.startsWith('[')) return '[';
    if (readableHost(host) == null) return host;
    final last = host.split('.').last;
    return last.startsWith('xn--') ? '' : '.$last';
  }

  static V _lastUsed<V>(
    LinkedHashMap<String, V> all,
    String key,
    int limit,
    V Function() create,
  ) {
    final value = all.remove(key) ?? create();
    all[key] = value;
    if (all.length > limit) all.remove(all.keys.first);
    return value;
  }
}

/// What is known about the addresses of one site in a conversation.
final class KnownSite {
  /// About the addresses of 10,000 links.
  static const int _limit = 50000;

  /// How far each session was read.
  final Map<String, double> places = {};

  /// Calls whose results have not come yet, by session, with their places.
  final Map<String, List<(double, ToolCallPart)>> open = {};

  /// What people have written themselves, which is never forgotten for what
  /// pages had to say.
  final Set<int> _ofPeople = {};
  Set<int> _recent = {};
  Set<int> _older = {};
  final Set<int> _inFiles = {};
  Set<int> _own = {};
  Set<int> _olderOwn = {};

  bool has(int number) =>
      _recent.contains(number) ||
      _older.contains(number) ||
      _ofPeople.contains(number);

  bool isOfPeople(int number) => _ofPeople.contains(number);

  bool isInFile(int number) => _inFiles.contains(number);

  void addInFile(int number) {
    if (_inFiles.length < _limit) _inFiles.add(number);
  }

  void add(Iterable<int> numbers, {bool isOfPeople = false}) {
    if (isOfPeople && _ofPeople.length < _limit) {
      _ofPeople.addAll(numbers);
      return;
    }
    _recent.addAll(numbers);
    if (_recent.length < _limit) return;
    _older = _recent;
    _recent = {};
  }

  /// Whether the agent has written the address itself before anybody gave it.
  bool isOwn(int number) => _own.contains(number) || _olderOwn.contains(number);

  void addOwn(int number) {
    if (has(number)) return;
    _own.add(number);
    if (_own.length < _limit) return;
    _olderOwn = _own;
    _own = {};
  }
}
