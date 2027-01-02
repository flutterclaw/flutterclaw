import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../encode/media_paths.dart';
import '../encode/names.dart';
import '../encode/outside_chat.dart';
import '../wire/method_table.dart';
import '../wire/params.dart';
import '../wire/refusals.dart';
import '../wire/staged_files.dart';

/// What `prompt.submit` takes besides the session, the text and the id.
const Map<String, Param> promptOptions = {
  'submission_id': Param.text,
  'input_id': Param.text,
  'queued': Param.flag,
  'interrupt_admission_id': Param.text,
  'attachments': Param.list,
  'finite': Param.flag,
  'unattended': Param.flag,
  'hermes_launched': Param.flag,
  'surface': Param.text,
  'voice_context': Param.text,
  'interrupted': Param.flag,
  'voice_turn': Param.flag,
  'voice_aside': Param.object,
  'hud_origin': Param.flag,
  'display_kind': Param.text,
  'title_preview': Param.text,
  'reply_to': Param.object,
  'turn_author': Param.any,
  'api_text': Param.text,
  'goal_resume': Param.text,
  'model_override': Param.object,
  'clarify_batch': Param.flag,
  'observe_computer': Param.flag,
  // The client sent it by itself, as a loop does. The phone names no client in
  // a turn and keeps no presence, so that changes only what [_outsideOf] says.
  'automatic': Param.flag,
  // Ours: the answer also goes to the messenger that the chat belongs to.
  'deliver': Param.flag,
};

const Set<String> _surfaces = {'desktop', 'cli', 'tui', 'hud', 'voice-live'};
const int _maxApiText = 1000000;
const int _maxVoiceContext = 16000;
const int _maxQuote = 2000;

/// Reads a `prompt.submit` request. Files that only the text mentions become
/// attachments, because no path of a client means anything to the agent.
Future<PromptSubmission> readPrompt(
  HermesCall call,
  SessionRecord session, {
  required String submissionId,
  required List<Attachment> files,
}) async {
  _checkSwitches(call);
  final interrupted = call.optText('interrupt_admission_id');
  if (interrupted != null && (interrupted.isEmpty || call.flag('queued'))) {
    throw invalidParams();
  }
  final said = await withoutFiles(call.runtime.media, call.text('text'));
  final forModel = call.optText('api_text');
  if (forModel != null && forModel.length > _maxApiText) throw invalidParams();
  final wasReworded = forModel != null && forModel.isNotEmpty;
  final override = _override(call, session);
  final outside = _outsideOf(call, session);
  return PromptSubmission(
    sessionId: session.id,
    submissionId: submissionId,
    text: wasReworded ? forModel : said.text,
    displayText: wasReworded ? said.text : null,
    attachments: together(files, said.files),
    context: _context(call, session, isDelivered: outside != null),
    model: override?.model,
    effort: override?.effort,
    isHidden: call.has('display_kind'),
    interruptAdmissionId: interrupted,
    authorName: _authorName(call),
    deliver: outside,
  );
}

/// Where else the answer goes, because the client asked for it. Null for only
/// here.
///
/// Something is said to another person in the name of the owner, so it takes a
/// client that may say yes to that: the app of the owner, or one that may
/// approve. Nobody is asked again, because the user chose it for this message,
/// which nobody did when the client sent it by itself.
DeliveryTarget? _outsideOf(HermesCall call, SessionRecord session) {
  if (!call.flag('deliver')) return null;
  final by = call.principal;
  final isOfOwner = by.surface == Surface.app || by.surface == Surface.client;
  // An agent that operates the screen could type into a program on this phone.
  if (!isOfOwner ||
      !by.canApprove ||
      by.isOnThisPhone ||
      call.flag('automatic')) {
    throw permissionDenied(field: 'deliver');
  }
  return outsideTarget(call.runtime, session) ??
      (throw refusal('unsupported_control', field: 'deliver'));
}

void _checkSwitches(HermesCall call) {
  final isFinite = call.flag('finite');
  final surface = call.optText('surface');
  final kind = call.optText('display_kind');
  final aside = call.optObject('voice_aside');
  final isBad =
      (surface != null && !_surfaces.contains(surface)) ||
      (call.has('voice_context') && surface != 'voice-live') ||
      (call.flag('hud_origin') && surface != 'voice-live') ||
      (kind != null && kind != 'hidden') ||
      (call.flag('hermes_launched') && !isFinite) ||
      // Only the terminal of a computer may run without anybody to ask, and
      // only a computer has a screen to watch.
      call.flag('unattended') ||
      call.flag('observe_computer') ||
      (aside != null && !_isAside(aside));
  if (isBad) throw invalidParams();
  // Goals are a feature of the reference the phone does not have.
  if (call.has('goal_resume')) {
    throw refusal('unsupported_control', field: 'goal_resume');
  }
}

bool _isAside(JsonMap aside) =>
    aside.keys.every(const {'spoken', 'mode'}.contains) &&
    switch (aside['spoken']) {
      false => true,
      true => const {'live', 'chained'}.contains(aside['mode']),
      _ => false,
    };

typedef _Override = ({ModelRef model, ReasoningEffort? effort});

_Override? _override(HermesCall call, SessionRecord session) {
  final wanted = call.optObject('model_override');
  if (wanted == null) return null;
  final name = wanted['model'];
  final provider = wanted['provider'];
  final reasoning = wanted['reasoning'];
  final effort = reasoning is String ? effortNamed(reasoning) : null;
  if (wanted.keys.any(
        (key) => !const {'model', 'provider', 'reasoning'}.contains(key),
      ) ||
      name is! String ||
      name.trim().isEmpty ||
      provider is! String? ||
      (wanted.containsKey('reasoning') && effort == null)) {
    throw invalidParams();
  }
  final model = modelNamed(
    call.runtime,
    name.trim(),
    provider: provider == null || provider.isEmpty ? null : provider,
    near: session.model ?? call.runtime.models.modelOf(call.agent),
  );
  if (model == null) {
    throw invalidParams(
      field: 'model_override.model',
      detail: 'no provider has the model ${name.trim()}',
    );
  }
  return (model: model, effort: effort);
}

/// What the client knows about the moment, for the model only.
String? _context(
  HermesCall call,
  SessionRecord session, {
  required bool isDelivered,
}) {
  final parts = [
    if (outsideChannel(call.runtime, session) case final channel?)
      if (isDelivered)
        'The user writes this in their own app, inside the ${channel.name} chat '
            'this conversation belongs to. The chat does not see this message, '
            'but your answer to it is sent there, word for word. Write it for '
            'the chat.'
      else
        'The user writes this in their own app. Nothing of it is sent to the '
            '${channel.name} chat this conversation belongs to, and neither is '
            'your answer.',
    if (call.optObject('reply_to') case final reply?) _quote(reply),
    if (call.optText('voice_context') case final heard? when heard.isNotEmpty)
      'What was said in the voice conversation before:\n'
          '${heard.length > _maxVoiceContext ? heard.substring(heard.length - _maxVoiceContext) : heard}',
    if (call.flag('interrupted'))
      'The user interrupted your last spoken reply before its end.',
  ];
  return parts.isEmpty ? null : parts.join('\n\n');
}

String _quote(JsonMap reply) {
  final excerpt = reply['excerpt'];
  final messageId = reply['message_id'];
  final rowId = reply['row_id'];
  final isNamed =
      (messageId is String && messageId.isNotEmpty) ||
      (rowId is int && rowId > 0);
  if (excerpt is! String || excerpt.trim().isEmpty || !isNamed) {
    throw invalidParams();
  }
  final whose = switch (reply['author']) {
    'assistant' => 'your earlier reply',
    'user' => 'their own earlier message',
    _ => throw invalidParams(),
  };
  final line = excerpt.trim().replaceAll(RegExp(r'\s+'), ' ');
  final quoted = line.length > _maxQuote ? line.substring(0, _maxQuote) : line;
  return 'The user is replying to $whose:\n> $quoted';
}

String? _authorName(HermesCall call) {
  if (!call.has('turn_author')) return null;
  final raw = call.params['turn_author'];
  final author = raw is String ? tryDecodeJsonObject(raw) : asJsonMap(raw);
  final name = author?.str('name')?.trim() ?? '';
  final id = author?.str('id')?.trim() ?? '';
  if (name.isEmpty && id.isEmpty) throw invalidParams();
  return name.isEmpty ? id : name;
}

/// The files a client names in `attachments`: `{path, mime}`, with a path it
/// got when it uploaded the file.
Future<List<Attachment>> namedFiles(HermesCall call) async {
  final items = call.params.list('attachments');
  if (items.length > StagedFiles.maxPerPrompt) {
    throw invalidParams(
      field: 'attachments',
      detail: 'limit is ${StagedFiles.maxPerPrompt} files per message',
    );
  }
  if (items.isEmpty) throw invalidParams();
  final files = <Attachment>[];
  for (final item in items) {
    final file = asJsonMap(item);
    final path = file?['path'];
    final mime = file?['mime'];
    if (file == null ||
        file.length != 2 ||
        path is! String ||
        mime is! String) {
      throw invalidParams();
    }
    files.add(
      await storedFile(call.runtime.media, path, mimeType: mime) ??
          (throw invalidParams(field: 'attachments')),
    );
  }
  return files;
}

/// The file behind a path of the media store. One that only an old message
/// refers to is taken up again under a new id. Null when there is none.
Future<Attachment?> storedFile(
  MediaService media,
  String path, {
  String? mimeType,
}) async {
  final found = MediaPaths.find(media, path);
  if (found == null) return null;
  if (found.attachment case final attachment?) return attachment;
  if (mimeType == null) return null;
  try {
    return await media.import(
      media.open(found.blob),
      name: found.name,
      mimeType: mimeType,
    );
  } on RuntimeRefusal catch (refused) {
    if (refused.reason != RefusalReason.notFound) rethrow;
    return null;
  }
}

final RegExp _reference = RegExp(
  r'@(?:file|image):(?:`(/media/[^`]+)`|(/media/[^\s`]+))',
);

/// [files] and those of [more] that are not among them.
List<Attachment> together(List<Attachment> files, List<Attachment> more) => [
  ...files,
  for (final file in more)
    if (files.every((other) => other.id != file.id)) file,
];

/// Splits [text] into what was written and the uploaded files it mentions. A
/// file within a sentence leaves its name behind. A mention of a file that is
/// gone stays as it is.
Future<({String text, List<Attachment> files})> withoutFiles(
  MediaService media,
  String text,
) async {
  if (!_reference.hasMatch(text)) {
    return (text: text, files: const <Attachment>[]);
  }
  final files = <Attachment>[];
  final lines = <String>[];
  for (final line in text.split('\n')) {
    final found = <String, String>{};
    for (final match in _reference.allMatches(line)) {
      final file = await storedFile(media, match[1] ?? match[2]!);
      if (file == null) continue;
      found[match[0]!] = file.name;
      if (files.every((other) => other.id != file.id)) files.add(file);
    }
    String replaced(String Function(String mention) by) =>
        line.replaceAllMapped(
          _reference,
          (match) => found.containsKey(match[0]) ? by(match[0]!) : match[0]!,
        );
    final isOnlyFiles = found.isNotEmpty && replaced((_) => '').trim().isEmpty;
    if (!isOnlyFiles) lines.add(replaced((mention) => found[mention]!));
  }
  return (text: lines.join('\n').trim(), files: files);
}
