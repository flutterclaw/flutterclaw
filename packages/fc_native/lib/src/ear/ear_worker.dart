import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../api/native_exception.dart';
import 'ear_functions.dart';
import 'heard_words.dart';

/// Where TinyASR is: the file of a library, or the address of its functions.
typedef EarPlace = ({String? library, int? address});

EarFunctions functionsAt(EarPlace place) => switch (place) {
  (:final int address, library: _) => EarFunctions.at(address),
  (address: _, :final library) => EarFunctions.of(
    DynamicLibrary.open(library!),
  ),
};

/// The version of `tinyasr.h` that the calls here are made for.
const int earVersion = 10;

sealed class _Order {
  const _Order(this.number);

  /// Of the sound it is about.
  final int number;
}

final class _Begin extends _Order {
  const _Begin(super.number, this.language, {required this.isLive});

  final String language;
  final bool isLive;
}

final class _Hear extends _Order {
  const _Hear(super.number, this.pcm);

  final Uint8List pcm;
}

final class _Finish extends _Order {
  const _Finish(super.number);
}

final class _Drop extends _Order {
  const _Drop(super.number);
}

final class _Start {
  const _Start(this.answers, this.place, this.model, this.voice);

  final SendPort answers;
  final EarPlace place;
  final String model;
  final String voice;
}

/// An isolate with one model in it: to listen takes longer than a picture on the
/// screen may wait. Its orders are answered one after the other.
final class EarWorker {
  EarWorker._(this._answers);

  /// Fails with a [NativeException] when the model cannot be loaded.
  static Future<EarWorker> open(
    EarPlace place,
    String model,
    String voice,
  ) async {
    final answers = ReceivePort();
    final worker = EarWorker._(answers);
    // First the port for orders, or why there is none.
    final ready = worker._expect();
    answers.listen(worker._onAnswer);
    try {
      await Isolate.spawn(
        _work,
        _Start(answers.sendPort, place, model, voice),
        onExit: answers.sendPort,
        debugName: 'ear',
      );
      worker._orders = await ready as SendPort;
      return worker;
    } on Object {
      answers.close();
      rethrow;
    }
  }

  final ReceivePort _answers;
  late final SendPort _orders;
  final List<Completer<Object?>> _waiting = [];
  int _last = 0;
  bool _isClosed = false;

  Future<Object?> _expect() {
    final answer = Completer<Object?>();
    _waiting.add(answer);
    return answer.future;
  }

  void _onAnswer(Object? answer) {
    if (answer == null) return _onExit();
    final asked = _waiting.removeAt(0);
    answer is _Problem
        ? asked.completeError(
            NativeException(NativeErrorCode.failed, answer.text),
          )
        : asked.complete(answer);
  }

  void _onExit() {
    _isClosed = true;
    _answers.close();
    for (final asked in _waiting) {
      asked.completeError(
        const NativeException(NativeErrorCode.cancelled, 'The ear is closed'),
      );
    }
    _waiting.clear();
  }

  Future<String> _order(_Order order) async {
    if (_isClosed) {
      throw const NativeException(
        NativeErrorCode.cancelled,
        'The ear is closed',
      );
    }
    final answer = _expect();
    _orders.send(order);
    return await answer as String;
  }

  Future<int> begin(String language, {required bool isLive}) async {
    final number = ++_last;
    await _order(_Begin(number, language, isLive: isLive));
    return number;
  }

  Future<String> hear(int number, Uint8List pcm) => _order(_Hear(number, pcm));
  Future<String> finish(int number) => _order(_Finish(number));
  Future<void> drop(int number) => _order(_Drop(number));

  /// After the orders before it. Whatever is asked later fails.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _orders.send(null);
  }
}

final class _Problem {
  const _Problem(this.text);

  final String text;
}

void _work(_Start start) {
  final answers = start.answers;
  final _Ear ear;
  try {
    ear = _Ear(functionsAt(start.place), start.model, start.voice);
  } on Object catch (error) {
    return answers.send(_Problem('$error'));
  }
  final orders = RawReceivePort();
  orders.handler = (Object? order) {
    if (order is! _Order) {
      ear.close();
      return orders.close();
    }
    try {
      answers.send(ear.follow(order));
    } on Object catch (error) {
      answers.send(_Problem('$error'));
    }
  };
  answers.send(orders.sendPort);
}

/// The model, in the isolate.
final class _Ear {
  _Ear(this._functions, String model, String voice) {
    final version = _functions.version();
    if (version != earVersion) throw StateError('TinyASR is $version');
    _models = using((arena) {
      final error = arena<Uint8>(_errorLength).cast<Utf8>();
      final models = _functions.loadFile(
        model.toNativeUtf8(allocator: arena),
        voice.toNativeUtf8(allocator: arena),
        error,
        _errorLength,
      );
      if (models == nullptr) throw StateError(error.toDartString());
      return models;
    });
  }

  static const int _errorLength = 512;

  final EarFunctions _functions;
  late final Pointer<Void> _models;
  final Map<int, _Sound> _sounds = {};

  String follow(_Order order) {
    switch (order) {
      case _Begin(:final number, :final language, :final isLive):
        _sounds[number] = _Sound(_functions, _begin(language, isLive), isLive);
        return '';
      case _Hear(:final number, :final pcm):
        return _of(number).hear(pcm);
      case _Finish(:final number):
        final sound = _of(number);
        try {
          return sound.finish();
        } finally {
          _sounds.remove(number)?.free();
        }
      case _Drop(:final number):
        _sounds.remove(number)?.free();
        return '';
    }
  }

  _Sound _of(int number) =>
      _sounds[number] ?? (throw StateError('Sound $number is over'));

  Pointer<Void> _begin(String language, bool isLive) => using((arena) {
    final code = language.toNativeUtf8(allocator: arena);
    final error = arena<Uint8>(_errorLength).cast<Utf8>();
    final sound = isLive
        ? _functions.sessionNew(
            _models,
            code,
            nullptr,
            0,
            0,
            error,
            _errorLength,
          )
        : _functions.fileNew(_models, code, 0, error, _errorLength);
    if (sound == nullptr) throw StateError(error.toDartString());
    return sound;
  });

  void close() {
    for (final sound in _sounds.values) {
      sound.free();
    }
    _functions.free(_models);
  }
}

final class _Sound {
  _Sound(this._functions, this._handle, this._isLive);

  final EarFunctions _functions;
  final Pointer<Void> _handle;
  final bool _isLive;
  final HeardWords _words = HeardWords();

  String hear(Uint8List pcm) {
    final data = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    using((arena) {
      final samples = arena<Float>(count);
      final list = samples.asTypedList(count);
      for (var i = 0; i < count; i++) {
        list[i] = data.getInt16(i * 2, Endian.little) / 32768;
      }
      if (_isLive) {
        _addEvents(_functions.sessionPush(_handle, samples, count));
      } else {
        _functions.filePush(_handle, samples, count);
        _drain();
      }
    });
    return _words.text;
  }

  String finish() {
    if (_isLive) {
      _addEvents(_functions.sessionFinish(_handle));
    } else {
      _functions.fileFinish(_handle);
      _drain();
    }
    return _words.text;
  }

  void free() =>
      _isLive ? _functions.sessionFree(_handle) : _functions.fileFree(_handle);

  void _addEvents(Pointer<Utf8> json) {
    if (json != nullptr) _words.addEvents(json.toDartString());
  }

  void _drain() {
    while (true) {
      final json = _functions.fileNext(_handle);
      if (json == nullptr) return;
      _words.addWords(json.toDartString());
    }
  }
}
