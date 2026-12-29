import 'package:fc_native/fc_native.dart';
import 'package:flutter/services.dart';

/// What may be logged about [error]: its type, and the code of what the phone
/// or a plugin refused, which says why. The message stays out, because it can
/// quote what the user wrote.
String kindOf(Object error) => switch (error) {
  NativeException(:final code) => 'NativeException ${code.name}',
  PlatformException(:final code) => 'PlatformException $code',
  _ => '${error.runtimeType}',
};
