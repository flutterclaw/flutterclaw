import '../../phone/sign_ins.dart';

/// What `localStorage` of a site gets when it is opened next. The [script] does
/// it, and leaves [mark] in the session of the tab.
typedef WaitingStorage = ({String mark, String script});

/// The sites a conversation has had open, and what waits for them there. It
/// outlasts the pages, which are closed after a while without use.
final class SiteMemory {
  /// A task goes to a few sites, and a site has a few paths with cookies of
  /// their own.
  static const int _mostSites = 60;
  static const int _mostPaths = 20;

  /// Paths by site, the least recently visited first.
  final Map<String, Set<String>> _visited = {};
  final Map<String, WaitingStorage> waiting = {};

  List<String> get sites => [..._visited.keys];

  void visit(Uri address) {
    final site = originOf(address);
    if (site == null) return;
    final paths = _visited.remove(site) ?? {};
    paths
      ..remove(address.path)
      ..add(address.path);
    if (paths.length > _mostPaths) paths.remove(paths.first);
    _visited[site] = paths;
    if (_visited.length > _mostSites) _visited.remove(_visited.keys.first);
  }

  /// Where to ask for the cookies of [site]: Android tells only those of the path
  /// that is asked for. [others] are paths that somebody else knows of.
  Set<Uri> addressesOf(String site, [Iterable<String> others = const []]) => {
    for (final path in {'/', ...?_visited[site], ...others})
      Uri.parse(site).replace(path: path.startsWith('/') ? path : '/$path'),
  };
}
