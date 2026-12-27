import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// The file at [path] as base64.
///
/// Read and encoded on another isolate, because 18 MB of video would stop the
/// screen for a tenth of a second.
Future<String> encodedFile(String path) =>
    Isolate.run(() => base64Encode(File(path).readAsBytesSync()));
