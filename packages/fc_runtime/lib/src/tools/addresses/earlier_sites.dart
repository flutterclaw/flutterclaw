import '../../kernel/kernel.dart';
import '../../services/cron/earlier_runs.dart';
import '../pipeline/untrusted.dart';
import '../tool_traits.dart' show WebRequest;
import 'address_finder.dart';
import 'given_addresses.dart';
import 'web_address.dart';

/// The sites that earlier runs of a routine have named after reading text of
/// others. A page can have put one there for the next run, with a place left for
/// something the agent knows.
///
/// Only these sites are looked at: a routine has addresses of its own, in its
/// files and in its head, and could do nothing without them from its second run
/// on.
final class EarlierSites {
  const EarlierSites(this._kernel, this._given);

  final Kernel _kernel;
  final GivenAddresses _given;

  /// Those of [requests] that go to one of these sites, or lead on to one, and
  /// that nobody has given to an earlier run either.
  List<WebRequest> among(Iterable<WebRequest> requests, Set<String> sessions) {
    final told = {for (final id in sessions) ..._toldIn(id)};
    if (told.isEmpty) return const [];
    bool isTold(Uri url) => switch (WebAddress.of(url)) {
      final address? => told.contains(ownerOf(address.site)),
      null => false,
    };
    return [
      for (final request in requests)
        if (request.address case final url?
            when _allIn(url).any(isTold) && !_isKnown(url, request, sessions))
          request
        else if (request.address == null &&
            !request.isInPage &&
            request.additions.any((text) => _writtenIn(text).any(isTold)))
          request,
    ];
  }

  Set<String> _toldIn(String sessionId) {
    final owners = <String>{};
    final texts = _kernel.store.transcript.readWith(
      secondHandOpening,
      sessionId,
    );
    for (final text in texts) {
      final from = text.indexOf(secondHandOpening);
      final to = text.indexOf(earlierClosing, from);
      findAddresses(text.substring(from, to < 0 ? null : to), (url) {
        if (WebAddress.of(url) case final address?) {
          owners.add(ownerOf(address.site));
        }
      });
    }
    return owners;
  }

  /// [url] and the addresses inside of it, to which its server may send on.
  static List<Uri> _allIn(Uri url) {
    final all = [url];
    var text = '$url'.split('://').skip(1).join('://');
    for (var i = 0; i < 3; i++) {
      all.addAll(_writtenIn(text, onlyWithScheme: true));
      try {
        text = Uri.decodeQueryComponent(text);
      } on ArgumentError {
        break;
      }
    }
    return all;
  }

  static List<Uri> _writtenIn(String text, {bool onlyWithScheme = false}) {
    final all = <Uri>[];
    findAddresses(text, onlyWithScheme: onlyWithScheme, all.add);
    return all;
  }

  /// Whether [url] tells its server nothing new, or stands in a file of the agent.
  bool _isKnown(Uri url, WebRequest request, Set<String> sessions) =>
      request.additions.isEmpty &&
      (sessions.any((id) => _given.isInOwnFile(id, url)) ||
          sessions
              .expand((id) => EarlierRuns.chatsBefore(_kernel, id))
              .toSet()
              .any((id) => _given.isGiven(id, url)));
}
