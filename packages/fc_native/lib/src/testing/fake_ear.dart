import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../api/native_ear.dart';
import '../api/native_exception.dart';

/// Hears text: the sound a test gives it is the words in UTF-8.
final class FakeEar implements NativeEar {
  bool isAble = true;

  /// What [open] fails with.
  NativeException? error;

  /// Whether the phone knows the recordings it gets.
  bool decodes = true;

  /// What was asked for, in words.
  final List<String> calls = [];
  int isOpen = 0;

  @override
  Future<bool> isThere() async => isAble;

  @override
  Future<OpenEar> open({required String model, required String voice}) async {
    calls.add('open ${model.split('/').last}');
    if (error case final error?) throw error;
    isOpen++;
    return _FakeOpenEar(this);
  }

  @override
  Future<bool> decode(String path, {required String to}) async {
    if (decodes) await File(path).copy(to);
    return decodes;
  }
}

final class _FakeOpenEar implements OpenEar {
  _FakeOpenEar(this._ear);

  final FakeEar _ear;

  @override
  Future<HeardSound> live(String language) async {
    _ear.calls.add('live $language');
    return _FakeSound(_ear);
  }

  @override
  Future<HeardSound> recording(String language) async {
    _ear.calls.add('recording $language');
    return _FakeSound(_ear);
  }

  @override
  void close() => _ear.isOpen--;
}

final class _FakeSound implements HeardSound {
  _FakeSound(this._ear);

  final FakeEar _ear;
  final BytesBuilder _all = BytesBuilder();

  String get _text => utf8.decode(_all.toBytes()).trim();

  @override
  Future<String> hear(Uint8List pcm) async {
    _all.add(pcm);
    return _text;
  }

  @override
  Future<String> finish() async {
    _ear.calls.add('finish');
    return _text;
  }

  @override
  Future<void> drop() async => _ear.calls.add('drop');
}
