import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart' show movedIn;
import 'package:path/path.dart' as p;

import '../../phone/encoded_file.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/tool_error.dart';
import '../support/workspace.dart';
import 'browser_page.dart';
import 'page_facts.dart';
import 'page_judge.dart';
import 'page_key.dart';
import 'page_sites.dart';

const String askUserHint =
    'Call browser_ask_user, and the user types them on the page.';

/// One step the user has agreed to.
final class BrowserStep {
  const BrowserStep({
    required this.ref,
    required this.name,
    this.text,
    this.file,
    this.key,
    this.presses = false,
  });

  /// Empty for a key that is meant for the whole page.
  final String ref;

  /// What the model said it is, and the user read.
  final String name;
  final String? text;

  /// Path of a file in the workspace, as the user read it.
  final String? file;

  /// A key that is pressed there, and nothing else.
  final PageKey? key;

  /// Whether Enter is pressed afterwards.
  final bool presses;

  /// For the user: `Write “Vera” into “Name”`.
  String inWords(Phrases say) {
    final field = quoted(name, max: 400);
    if (key case final key?) {
      return ref.isEmpty
          ? say('Press {key} on the page', {'key': key.shown})
          : say('Press {key} in {field}', {'key': key.shown, 'field': field});
    }
    if (file case final path?) {
      final values = {'file': quoted(path, max: 1024), 'field': field};
      return presses
          ? say('Give the file {file} to {field}, and press Enter', values)
          : say('Give the file {file} to {field}', values);
    }
    if (text case final text?) {
      if (text.isEmpty) {
        return presses
            ? say('Empty {field}, and press Enter', {'field': field})
            : say('Empty {field}', {'field': field});
      }
      if (text.length <= 200 && !text.contains('\n')) {
        final values = {'text': quoted(text), 'field': field};
        return presses
            ? say('Write {text} into {field}, and press Enter', values)
            : say('Write {text} into {field}', values);
      }
      // A longer text stands below, so that no quote in it can end it early.
      final line = presses
          ? say('Write into {field}, and press Enter:', {'field': field})
          : say('Write into {field}:', {'field': field});
      return '$line\n    ${movedIn(text, maxLength: 6000, say: say)}';
    }
    return presses
        ? say('Press Enter in {field}', {'field': field})
        : say('Tap {field}', {'field': field});
  }
}

/// Clients of other programs leave out the middle of a longer card. Only the
/// text of a single step may lose something there, never a step.
const int _shownOnCard = 2000;

List<BrowserStep> readSteps(
  List<Object?> values, {
  required String Function(String text) refOf,
}) {
  if (values.isEmpty) throw const PhoneToolError('"steps" is empty.');
  final isShown =
      canonicalJson(values).length <= _shownOnCard ||
      values.length == 1 &&
          canonicalJson({...?asJsonMap(values.single), 'text': ''}).length <=
              _shownOnCard ~/ 2;
  if (!isShown) {
    throw const PhoneToolError(
      'The user cannot see all of these steps at once. Put a long text into a '
      'call of its own, and the other steps into several calls.',
    );
  }
  return [
    for (final value in values)
      if (asJsonMap(value) case final step?)
        if (step.text('key') case final key?)
          _keyStep(step, key, refOf)
        else
          BrowserStep(
            ref: refOf(step.str('ref') ?? ''),
            name:
                step.str('name') ??
                (throw const PhoneToolError('A step has no "name".')),
            text: switch (step['text']) {
              null => null,
              final String text when text.length > 20000 =>
                throw const PhoneToolError(
                  'A text is longer than 20000 characters.',
                ),
              final Object text => '$text',
            },
            file: step.text('file'),
            presses: step.flag('enter'),
          )
      else
        throw const PhoneToolError('Each step is an object with "ref".'),
  ];
}

BrowserStep _keyStep(
  JsonMap step,
  String text,
  String Function(String text) refOf,
) {
  if (step['text'] != null || step['file'] != null) {
    throw const PhoneToolError(
      'A step has "key" or "text" or "file". Put them into several steps.',
    );
  }
  final key = PageKey.parse(text);
  final ref = step.text('ref');
  if (ref == null && key.mayPress) {
    throw const PhoneToolError('Say with "ref" where Enter or Space goes.');
  }
  return BrowserStep(
    ref: ref == null ? '' : refOf(ref),
    name: ref == null
        ? ''
        : step.str('name') ??
              (throw const PhoneToolError('A step has no "name".')),
    key: key,
  );
}

/// Where a link leads when it is one, rather than a button in its clothes.
Uri? linkOf(PageFacts facts) {
  final text = facts.linkText.trim();
  if (text.isEmpty || text == '#' || text.startsWith('#!')) return null;
  if (text.toLowerCase().startsWith('javascript:')) return null;
  return Uri.tryParse(facts.link);
}

/// Whether [link] leads to a place in the page that it is on.
bool isPlaceInPage(PageFacts facts, Uri link) =>
    link.hasFragment &&
    link.removeFragment() == facts.address?.removeFragment();

/// Whether [link] opens or closes a part of its page when it is tapped.
///
/// A place in the page says nothing by itself: `#delete` can be a button that
/// deletes. So only what the page marks as a tab, a fold or a menu counts. What
/// begins with a slash is an address for the scripts of the page.
bool opensPart(PageFacts facts, Uri link) =>
    facts.isSwitch &&
    !facts.opensWindow &&
    !link.fragment.startsWith('/') &&
    (facts.linkText.trim().startsWith('#') || isPlaceInPage(facts, link));

/// The action of browser_act that covers [deed].
String actionFor(Deed deed) => switch (deed) {
  Deed.look || Deed.act => 'act',
  Deed.signIn => 'sign_in',
  Deed.commit || Deed.never => 'commit',
};

/// Does what the user agreed to, and stops as soon as the page is not what they
/// were told.
final class BrowserSteps {
  const BrowserSteps(
    this._page, {
    required this._workspace,
    required this._site,
    required this._most,
    required this._cancel,
  });

  static const int _maxFile = 8 * 1024 * 1024;

  final BrowserPage _page;
  final WorkspaceFolder _workspace;
  final String _site;

  /// The most far-reaching thing the user has agreed to.
  final Deed _most;
  final CancelToken _cancel;

  /// Returns what was done, in one or a few lines.
  Future<String> run(List<BrowserStep> steps) async {
    // Look at all of them first, so that a mistake in the last one is found
    // before the first one is done.
    for (final step in steps) {
      await _check(step);
    }
    final done = <String>[];
    final start = _page.address;
    for (final (index, step) in steps.indexed) {
      try {
        _cancel.throwIfCancelled();
        if (index > 0) {
          if (_page.address?.removeFragment() != start?.removeFragment()) {
            return _stopped(done, step, 'The page is another one now.');
          }
          await _check(step);
        }
        done.add(await _do(step));
      } on StaleReference {
        if (index == 0) rethrow;
        return _stopped(done, step, '${step.ref} is gone from the page.');
      } on PhoneToolError catch (error) {
        if (index == 0) rethrow;
        return _stopped(done, step, error.message);
      }
    }
    return 'Done: ${done.join(', ')}.';
  }

  static String _stopped(List<String> done, BrowserStep at, String why) =>
      'Done: ${done.join(', ')}. Not done: ${at.ref.isEmpty ? 'the key' : at.ref} and what comes after it. '
      '$why';

  Future<void> _check(BrowserStep step) async {
    if (step.ref.isEmpty) return _page.checkSite(plainHost(_site));
    final facts = await _page.look(step.ref);
    final name = oneLineOf(facts.name, 200);
    if (plainHost(facts.host) != plainHost(_site) ||
        plainHost(_page.host) != plainHost(_site)) {
      throw PhoneToolError(
        'The page is from ${oneLineOf(_page.host, 100)}, not from '
        '${oneLineOf(_site, 100)}. Nothing was done.',
      );
    }
    if (!_isSameName(name, step.name)) {
      throw PhoneToolError(
        '${step.ref} is the ${facts.role} "$name", not '
        '"${oneLineOf(step.name, 100)}". Ask again with the name it has.',
      );
    }
    if (facts.isDisabled) {
      throw PhoneToolError('${step.ref} ("$name") cannot be used yet.');
    }
    if (step.file case final path?) {
      _workspace.existingFile(path);
    } else if (facts.type == 'file') {
      throw PhoneToolError(
        '${step.ref} ("$name") takes a file: give the path in "file".',
      );
    }
    final key = step.key;
    if (key != null) {
      // Only these two can press the button that has them.
      if (facts.isEditable && judgeTyping(facts).deed == Deed.never) {
        throw PhoneToolError('${judgeTyping(facts).reason} $askUserHint');
      }
      if (!key.mayPress || key.name == ' ' && facts.isText) return;
      return _mayDo(
        step,
        name,
        facts.isText ? judgeEnter(facts) : judgeTap(facts),
      );
    }
    final writes = step.text != null || step.file != null;
    if (writes || step.presses) {
      if (!facts.isEditable) {
        throw PhoneToolError('${step.ref} ("$name") is not a field.');
      }
      final (:deed, :reason) = judgeTyping(facts);
      if (writes && deed == Deed.never) {
        throw PhoneToolError('$reason $askUserHint');
      }
      if (!step.presses) return;
    }
    _mayDo(step, name, step.presses ? judgeEnter(facts) : judgeTap(facts));
  }

  void _mayDo(BrowserStep step, String name, Judgement judged) {
    if (judged.deed.index <= _most.index) return;
    throw PhoneToolError(
      '${step.ref} ("$name") needs action ${actionFor(judged.deed)}. '
      '${judged.reason}',
    );
  }

  Future<String> _do(BrowserStep step) async {
    final name = '"${oneLineOf(step.name, 60)}"';
    if (step.key case final key?) {
      final ref = step.ref.isEmpty ? null : step.ref;
      await _page.press(ref, key, _cancel);
      return 'pressed ${key.shown}${ref == null ? '' : ' in $name'}';
    }
    final done = await _put(step, name);
    if (step.presses) {
      await _page.enter(step.ref, _cancel);
      return done ?? 'pressed Enter in $name';
    }
    if (done != null) return done;
    await _page.tap(step.ref, _cancel);
    return 'tapped $name';
  }

  /// Gives the element its file or its text, if the step has one.
  Future<String?> _put(BrowserStep step, String name) async {
    if (step.file case final given?) {
      // Found again, because a program in the sandbox may have put a link to
      // something else there since.
      final path = _workspace.existingFile(given);
      if (File(path).lengthSync() > _maxFile) {
        throw const PhoneToolError('Only files up to 8 MB can be given.');
      }
      await _page.giveFile(
        step.ref,
        name: p.basename(path),
        type: _typeOf(path),
        data: await encodedFile(path),
      );
      await _page.settled();
      return '$name has the file ${p.basename(path)}';
    }
    if (step.text case final text?) {
      final value = await _page.fill(step.ref, text);
      return text.isEmpty
          ? '$name is empty'
          : '$name is "${oneLineOf(value, 60)}"';
    }
    return null;
  }

  /// Capitals, spaces and the kind of quotes do not matter, and a name that was
  /// shown cut may be given cut.
  static bool _isSameName(String real, String given) {
    String plain(String text) => oneLineOf(
      text,
      400,
    ).toLowerCase().replaceAll(RegExp('[\u2018\u2019\u201c\u201d]'), "'");
    final a = plain(real);
    final b = plain(given);
    if (a == b) return true;
    final shorter = b.endsWith('…') ? b.substring(0, b.length - 1) : null;
    return shorter != null && shorter.length >= 40 && a.startsWith(shorter);
  }

  static String _typeOf(String path) => switch (p
      .extension(path)
      .toLowerCase()) {
    '.jpg' || '.jpeg' => 'image/jpeg',
    '.png' => 'image/png',
    '.webp' => 'image/webp',
    '.gif' => 'image/gif',
    '.heic' => 'image/heic',
    '.pdf' => 'application/pdf',
    '.txt' || '.md' => 'text/plain',
    '.csv' => 'text/csv',
    '.json' => 'application/json',
    '.html' => 'text/html',
    '.mp4' => 'video/mp4',
    '.mp3' => 'audio/mpeg',
    '.zip' => 'application/zip',
    '.doc' => 'application/msword',
    '.docx' =>
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    '.xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    _ => 'application/octet-stream',
  };
}
