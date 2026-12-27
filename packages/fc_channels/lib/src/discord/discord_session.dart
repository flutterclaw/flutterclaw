import 'dart:collection';

import '../adapter/channel_adapter.dart';

/// A gateway session that can be resumed: what `READY` said and how far its
/// events are safe.
final class DiscordSession {
  String? id;
  Uri? resumeUrl;

  /// False when the last attempt did not get through to [resumeUrl]. A session
  /// can also be resumed at the general address.
  bool reachesResumeUrl = true;
  ChannelAccount? account;
  String? applicationId;

  /// The newest sequence number seen, which heartbeats report.
  int? sequence;

  /// Attempts to resume in a row that reached Discord and were not confirmed.
  int failedResumes = 0;

  /// Sequence numbers of events that are not stored yet.
  final SplayTreeSet<int> _unstored = SplayTreeSet();

  /// After a few attempts that led nowhere, a new session is the way back.
  bool get isResumable => id != null && failedResumes < 3;

  /// The last event after which nothing is missing on disk. Resuming from here
  /// makes Discord send the others again.
  int? get resumeSequence => _unstored.isEmpty ? sequence : _unstored.first - 1;

  void unstored(int number) => _unstored.add(number);

  void stored(int number) => _unstored.remove(number);
}
