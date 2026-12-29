import 'package:fc_whatsapp/src/api/closed.dart';
import 'package:test/test.dart';

/// A [WaClosed] with [end], and with [code] if it is given.
Matcher closedAs(WaEnd end, [int? code]) {
  final matcher = isA<WaClosed>().having((closed) => closed.end, 'end', end);
  return code == null
      ? matcher
      : matcher.having((closed) => closed.code, 'code', code);
}
