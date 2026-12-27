import 'package:meta/meta.dart';

/// A database that could not be read and was moved out of the way.
@immutable
final class DamagedCopy {
  const DamagedCopy({required this.path, required this.at});

  /// Its log may lie next to it, with `-wal` at the end of the name.
  final String path;
  final DateTime at;

  @override
  bool operator ==(Object other) =>
      other is DamagedCopy && other.path == path && other.at == at;

  @override
  int get hashCode => Object.hash(path, at);
}

/// Whether the runtime can store what happens.
@immutable
final class DataState {
  const DataState({this.isFull = false, this.damagedCopy});

  /// The phone had no space left for the last thing that was to be stored.
  /// Prompts are refused and running turns fail until there is some.
  final bool isFull;

  /// The latest database that was set aside, for as long as the file is there.
  /// The runtime started with an empty one instead.
  final DamagedCopy? damagedCopy;

  @override
  bool operator ==(Object other) =>
      other is DataState &&
      other.isFull == isFull &&
      other.damagedCopy == damagedCopy;

  @override
  int get hashCode => Object.hash(isFull, damagedCopy);
}

/// The database of the runtime, for whoever looks after the phone's storage.
abstract interface class DataService {
  DataState get state;

  /// Emits when [state] is another one.
  Stream<DataState> get changes;

  /// Finds out whether there is space again and whether a damaged copy is still
  /// there. Call it when the user comes back to the app: nothing is written
  /// while the agents rest, so [state] would stay as it was.
  DataState check();

  /// Writes a complete copy of the database to [path], a file that does not
  /// exist yet. The agents go on working. What they store meanwhile is in the
  /// copy too.
  ///
  /// A home directory with the copy as its `state.db` opens like this one.
  /// Nothing is left at [path] when it fails, or when the runtime closes first.
  Future<void> copyTo(String path);
}
