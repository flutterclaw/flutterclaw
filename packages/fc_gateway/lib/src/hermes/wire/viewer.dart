import 'package:fc_runtime/fc_runtime.dart';

import 'wire_frame.dart';

/// A client that watches sessions and may answer their agents.
abstract interface class Viewer {
  void deliver(WireFrame frame);

  /// Whether it answers requests of the server, not only events.
  bool get takesRequests;
  Principal get principal;
}
