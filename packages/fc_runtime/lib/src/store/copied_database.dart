import 'state_db.dart';

/// Moves the damaged copy at [path] aside, like the runtime does with its own
/// database, and puts an empty one in its place. Returns where the damaged one
/// is: a runtime that starts with both tells of it in `ClawRuntime.data`.
String replaceDamagedCopy(String path) {
  final aside = StateDb.setAside(path);
  StateDb.open(path).close();
  return aside;
}
