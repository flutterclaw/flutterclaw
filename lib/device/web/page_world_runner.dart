import 'dart:convert';
import 'dart:math';

import 'web_engine.dart';

/// Runs async functions in the world of the page, where only plain expressions
/// can be evaluated.
///
/// For Android: the WebView there has no worlds of its own for an app, and those
/// that the plugin builds out of frames fail under a strict content security
/// policy. Its bridge for answers would be open to the page as well, so the
/// answer is left under a random name and fetched from there. A page that finds
/// it can lie about itself, which it could do anyway.
final class PageWorldRunner {
  PageWorldRunner(this._evaluate, {this._wait = Future.delayed, Random? random})
    : _slot =
          '_${(random ?? Random.secure()).nextInt(1 << 32).toRadixString(36)}'
          '${(random ?? Random.secure()).nextInt(1 << 32).toRadixString(36)}';

  /// Returns the value of an expression, decoded from JSON.
  final Future<Object?> Function(String source) _evaluate;
  final Future<void> Function(Duration duration) _wait;
  final String _slot;
  int _next = 0;

  static const List<int> _pauses = [0, 10, 20, 40, 80, 100];

  /// Never completes when the page hangs, so give it a limit. [isWanted] ends
  /// the wait when nobody needs the answer any more.
  Future<Object?> run(
    String body,
    Map<String, Object?> arguments, {
    bool Function()? isWanted,
  }) async {
    final id = _next++;
    final names = arguments.keys.join(', ');
    final values = [for (final value in arguments.values) jsonEncode(value)];
    final started = await _evaluate('''
(() => {
  if (!window.$_slot) Object.defineProperty(window, '$_slot', { value: { __proto__: null }, configurable: true });
  const slot = window.$_slot[$id] = { state: 0, value: null };
  (async () => {
    try {
      const value = await (async function ($names) {
$body
      })(${values.join(', ')});
      slot.value = value === undefined ? null : value;
      slot.state = 1;
    } catch (error) {
      slot.value = String(error).slice(0, 300);
      slot.state = 2;
    }
  })();
  return true;
})()''');
    if (started != true) throw const ScriptFailed('It did not start.');
    for (var tries = 0; isWanted?.call() ?? true; tries++) {
      await _wait(Duration(milliseconds: _pauses[min(tries, 5)]));
      final answer = await _evaluate('''
(() => {
  const slots = window.$_slot;
  const slot = slots && slots[$id];
  if (!slot || !slot.state) return slot ? { state: 0 } : { state: 3 };
  delete slots[$id];
  return slot;
})()''');
      switch (answer) {
        case {'state': 0}:
          continue;
        case {'state': 1, 'value': final value}:
          return value;
        case {'state': 2, 'value': final error}:
          throw ScriptFailed('$error');
        default:
          throw const ScriptFailed('The document is another one now.');
      }
    }
    throw const ScriptFailed('Nobody waits for it any more.');
  }
}
