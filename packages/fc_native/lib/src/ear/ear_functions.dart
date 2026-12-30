import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// The functions of TinyASR that are used here, see `tinyasr.h`.
final class EarFunctions {
  EarFunctions._(
    Pointer<NativeFunction<T>> Function<T extends Function>(String) find,
  ) : version = find<Uint32 Function()>('version').asFunction(),
      loadFile =
          find<
                Pointer<Void> Function(
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                  Pointer<Utf8>,
                  Size,
                )
              >('load_file')
              .asFunction(),
      free = find<Void Function(Pointer<Void>)>('free').asFunction(),
      sessionNew =
          find<
                Pointer<Void> Function(
                  Pointer<Void>,
                  Pointer<Utf8>,
                  Pointer<Void>,
                  Uint32,
                  Int,
                  Pointer<Utf8>,
                  Size,
                )
              >('session_new')
              .asFunction(),
      sessionPush =
          find<Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, Size)>(
            'session_push',
          ).asFunction(),
      sessionFinish = find<Pointer<Utf8> Function(Pointer<Void>)>(
        'session_finish',
      ).asFunction(),
      sessionFree = find<Void Function(Pointer<Void>)>('session_free')
          .asFunction(),
      fileNew =
          find<
                Pointer<Void> Function(
                  Pointer<Void>,
                  Pointer<Utf8>,
                  Uint32,
                  Pointer<Utf8>,
                  Size,
                )
              >('file_new')
              .asFunction(),
      filePush = find<Void Function(Pointer<Void>, Pointer<Float>, Size)>(
        'file_push',
      ).asFunction(),
      fileFinish = find<Void Function(Pointer<Void>)>('file_finish')
          .asFunction(),
      fileNext = find<Pointer<Utf8> Function(Pointer<Void>)>('file_next')
          .asFunction(),
      fileFree = find<Void Function(Pointer<Void>)>('file_free').asFunction();

  /// From the library that the app for Android has. Throws an [ArgumentError]
  /// when it is not there.
  factory EarFunctions.of(DynamicLibrary library) => EarFunctions._(
    <T extends Function>(name) => library.lookup('tinyasr_$name'),
  );

  /// From the list of `fc_ear_functions` at [address].
  factory EarFunctions.at(int address) {
    final list = Pointer<Pointer<Void>>.fromAddress(address);
    return EarFunctions._(
      <T extends Function>(name) => list[names.indexOf(name)].cast(),
    );
  }

  /// In the order of `fc_ear.c`.
  static const List<String> names = [
    'version',
    'load_file',
    'free',
    'session_new',
    'session_push',
    'session_finish',
    'session_free',
    'file_new',
    'file_push',
    'file_finish',
    'file_next',
    'file_free',
  ];

  final int Function() version;
  final Pointer<Void> Function(
    Pointer<Utf8> model,
    Pointer<Utf8> voice,
    Pointer<Utf8> error,
    int errorLength,
  )
  loadFile;
  final void Function(Pointer<Void> models) free;

  final Pointer<Void> Function(
    Pointer<Void> models,
    Pointer<Utf8> language,
    Pointer<Void> clock,
    int beam,
    int isFrugal,
    Pointer<Utf8> error,
    int errorLength,
  )
  sessionNew;
  final Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int) sessionPush;
  final Pointer<Utf8> Function(Pointer<Void>) sessionFinish;
  final void Function(Pointer<Void>) sessionFree;

  final Pointer<Void> Function(
    Pointer<Void> models,
    Pointer<Utf8> language,
    int beam,
    Pointer<Utf8> error,
    int errorLength,
  )
  fileNew;
  final void Function(Pointer<Void>, Pointer<Float>, int) filePush;
  final void Function(Pointer<Void>) fileFinish;
  final Pointer<Utf8> Function(Pointer<Void>) fileNext;
  final void Function(Pointer<Void>) fileFree;
}
