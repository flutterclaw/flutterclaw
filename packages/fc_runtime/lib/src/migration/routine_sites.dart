import 'package:logging/logging.dart';

import '../api/cron.dart';
import '../store/state_db.dart';
import '../store/transcript_store.dart';
import '../tools/addresses/address_finder.dart';
import '../tools/addresses/web_address.dart';
import '../tools/net/host_name.dart';
import '../tools/pipeline/arguments.dart';
import 'migration_failure.dart';

final Logger _log = Logger('fc.migration');

/// The sites that [routine] has opened in version 1 of its own accord, as its old
/// conversation in [db] has them: the service for the weather, or the one for the
/// prices. It makes the addresses there itself, each day another one, which the
/// user has to allow after text of others.
///
/// A site that something in the conversation had named before does not count,
/// because a page or a message can have led there. The one that starts a routine
/// writes to it as well, so of its messages only the task counts as given.
///
/// Texts of anybody are read here, and none of them may keep the phone from moving
/// in. A routine without its sites only asks for them.
List<String> sitesOpenedBy(CronJob routine, StateDb db) {
  try {
    return _openedBy(routine, db);
  } on Object catch (error, stack) {
    if (postponementFor(error) != null) rethrow;
    _log.severe('The sites of a routine were skipped: ${error.runtimeType}');
    _log.fine('Skipped at', null, stack);
    return const [];
  }
}

List<String> _openedBy(CronJob routine, StateDb db) {
  final sessionId = routine.lastSessionId;
  if (sessionId == null) return const [];
  final transcript = TranscriptStore(db);
  final inTask = <String>{};
  findAddresses(routine.prompt, (url) {
    if (WebAddress.of(url) case final address?) {
      inTask.add(ownerOf(address.site));
    }
  });
  final isOwn = <String, bool>{};
  // What was opened last is at the end.
  final sites = <String>{};
  for (final (place, call) in transcript.callsOf(sessionId, _openers)) {
    final arguments = decodeArguments(call.argumentsJson).arguments;
    final url = Uri.tryParse(switch (arguments?['url']) {
      final String text => text.trim(),
      _ => '',
    });
    if (url == null || !(url.isScheme('https') || url.isScheme('http'))) {
      continue;
    }
    // A service that turns pages into text gets the address of one in its own.
    for (final address in [url, ...addressesInside(url)].map(WebAddress.of)) {
      final site = address?.site;
      if (site == null) continue;
      final owner = ownerOf(site);
      final isItsOwn = isOwn[owner] ??=
          inTask.contains(owner) ||
          !transcript.isNamedBefore(sessionId, place, {
            owner,
            ?readableHost(owner),
          }, alsoByUser: routine.schedule is RunWhen);
      if (!isItsOwn) continue;
      sites
        ..remove(site)
        ..add(site);
    }
  }
  return [...sites.skip(sites.length > _most ? sites.length - _most : 0)];
}

/// More than a routine has services, and as many as a page can still show.
const int _most = 30;

/// The tools of version 1 that opened the address in `url`.
const Set<String> _openers = {
  'web_fetch', 'web_browse', 'http_request', 'media_play', //
};
