import 'dart:typed_data';

import 'package:flutterclaw/app/services/web_pictures.dart';

/// A web in which only [there] is.
final class FakeWebPictures implements WebPictures {
  final Map<Uri, Uint8List> there = {};

  /// What was fetched, in this order.
  final List<Uri> asked = [];

  @override
  Future<Uint8List> read(Uri address) async {
    asked.add(address);
    return there[address] ?? (throw const FormatException('Not there'));
  }

  @override
  Future<void> clear() async => there.clear();
}
