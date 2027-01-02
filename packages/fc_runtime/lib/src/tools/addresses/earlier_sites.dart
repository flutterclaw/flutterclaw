import '../../kernel/kernel.dart';
import '../../services/cron/earlier_runs.dart';
import '../pipeline/untrusted.dart';
import '../tool_traits.dart' show WebRequest;
import 'address_finder.dart';
import 'given_addresses.dart';
import 'noted_calls.dart';
import 'routine_pages.dart';
import 'web_address.dart';

/// The sites that earlier runs of a routine have named after reading text of
/// others: in what they told, or in a file that the next run may read. A page can
/// have put one there for it, with a place left for something the agent knows.
///
/// Only these sites are looked at, and not those the routine had opened of its own
/// accord ([RoutinePages]): it has addresses of its own, in its files and in its
/// head, and could do nothing without them from its second run on.
final class EarlierSites {
  const EarlierSites(this._kernel, this._given);

  final Kernel _kernel;
  final GivenAddresses _given;

  /// Those of [requests] that go to one of these sites, or lead on to one, and
  /// that nobody has given to an earlier run either. None outside of a routine.
  ///
  /// Nothing of others was read in [sessions], so whatever else they open is noted
  /// as the routine's own.
  List<WebRequest> among(Iterable<WebRequest> requests, Set<String> sessions) {
    final jobId = sessions.map(_kernel.store.cron.jobOf).nonNulls.firstOrNull;
    if (jobId == null) return const [];
    final before = {
      for (final id in sessions) ...EarlierRuns.chatsBefore(_kernel, id),
    };
    final own = RoutinePages(_kernel.store.meta, jobId);
    // The runs of a version that did not note them.
    if (!own.isBegun) own.add(before.expand(_openedFirst));
    final named = {
      for (final id in sessions) ..._toldIn(id),
      for (final id in before) ..._writtenIn(id),
    };
    bool isNamed(Uri url) => switch (WebAddress.of(url)) {
      final address? => named.contains(ownerOf(address.site)),
      null => false,
    };
    bool isStrange(Uri url) => isNamed(url) && !own.has(url);
    final strange = [
      for (final request in requests)
        if (request.address case final url?
            when _allIn(url).any(isStrange) &&
                !_isKnown(url, request, sessions, before))
          request
        else if (request.address == null &&
            !request.isInPage &&
            request.additions.any((text) => _sitesIn(text).any(isStrange)))
          request,
    ];
    own.add([
      for (final request in requests)
        if (request.address case final url?)
          for (final part in _allIn(url))
            if (!isNamed(part)) part,
    ]);
    return strange;
  }

  /// The owners of the sites in what [sessionId] was told of earlier runs.
  Set<String> _toldIn(String sessionId) {
    final owners = <String>{};
    final texts = _kernel.store.transcript.readWith(
      secondHandOpening,
      sessionId,
    );
    for (final text in texts) {
      final from = text.indexOf(secondHandOpening);
      final to = text.indexOf(earlierClosing, from);
      owners.addAll(_ownersIn(text.substring(from, to < 0 ? null : to)));
    }
    return owners;
  }

  /// The owners of the sites in what the run in [sessionId] has written into files
  /// after it had read text of others.
  Set<String> _writtenIn(String sessionId) {
    final transcript = _kernel.store.transcript;
    final owners = <String>{};
    final first = transcript.firstWith(_strangers, sessionId);
    final others = {
      for (final row in _kernel.store.subagents.below(sessionId)) row.sessionId,
    };
    for (final id in {sessionId, ...others}) {
      // What a subagent is told can have such text in it as well.
      final from = id == sessionId || first == null
          ? transcript.firstWith(_strangers, id)
          : 0.0;
      if (from == null) continue;
      for (final (place, part) in transcript.callsOf(id, {
        ..._writers,
        'tool_call',
      })) {
        if (place < from) continue;
        if (!(transcript.wasExecuted(id, part.id, place) ?? false)) continue;
        for (final call in callsIn(part)) {
          if (!_writers.contains(call.name)) continue;
          textsIn({...call.arguments}..remove('path'))
              .map(_ownersIn)
              .forEach(owners.addAll);
        }
      }
    }
    return owners;
  }

  /// What the run in [sessionId] has opened before it read anything of others.
  Iterable<Uri> _openedFirst(String sessionId) => _given.openedIn(
    sessionId,
    before:
        _kernel.store.transcript.firstWith(_strangers, sessionId) ??
        double.infinity,
  );

  static Iterable<String> _ownersIn(String text) =>
      _sitesIn(text)
          .map(WebAddress.of)
          .nonNulls
          .map((address) => ownerOf(address.site));

  /// [url] and the addresses inside of it, to which its server may send on.
  static Iterable<Uri> _allIn(Uri url) => [url, ...addressesInside(url)];

  static List<Uri> _sitesIn(String text) {
    final all = <Uri>[];
    findAddresses(text, all.add);
    return all;
  }

  /// Whether [url] tells its server nothing new, or stands in a file of the agent.
  bool _isKnown(
    Uri url,
    WebRequest request,
    Set<String> sessions,
    Set<String> before,
  ) =>
      request.additions.isEmpty &&
      (sessions.any((id) => _given.isInOwnFile(id, url)) ||
          before.any((id) => _given.isGiven(id, url)));

  static const Set<String> _strangers = {untrustedOpening, secondHandOpening};
  static const Set<String> _writers = {'write_file', 'patch', 'make_document'};
}
