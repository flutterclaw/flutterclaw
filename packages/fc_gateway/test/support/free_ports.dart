import 'dart:io';

/// Ports that nobody uses at the moment.
Future<List<int>> freePorts(int count) async {
  final sockets = [
    for (var i = 0; i < count; i++)
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
  ];
  final ports = [for (final socket in sockets) socket.port];
  for (final socket in sockets) {
    await socket.close();
  }
  return ports;
}
