import 'package:fc_hermes/fc_hermes.dart';

import '../../timeline/timeline_book.dart';

/// A chat that is kept up to date with the one of a machine.
abstract interface class SyncedChat {
  TimelineBook get book;

  /// The machine works on it, as far as it has said.
  bool get isRunning;

  /// Takes what runs and what waits in line, before rows and events are shown
  /// that need to know it.
  void takeState(HermesSnapshot snapshot);

  /// Applies an event. Unless it [isNews], the state that was taken is newer,
  /// and only what it says about the conversation counts.
  void takeEvent(HermesFrame frame, {bool isNews});

  /// Events were missed that the machine cannot repeat.
  void eventsLost();

  /// Everything up to [snapshot] is shown. Takes what waits for the user.
  void takeOpenAsks(HermesSnapshot snapshot);

  /// Everything is shown. Takes the requests on the socket that came before
  /// somebody looked at the chat.
  void takeOpenRequests();

  /// The end of the chat is shown as the machine has it stored.
  void endWasRead();

  /// Something about the connection changed that the chat shows.
  void syncChanged();
}
