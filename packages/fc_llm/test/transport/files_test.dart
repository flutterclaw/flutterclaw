import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/src/provider/profile.dart';
import 'package:fc_llm/src/transport/media_rules.dart';
import 'package:test/test.dart';

import '../support/encoding.dart';
import '../support/harness.dart';

/// One file of every kind people send, by MIME type.
const Map<String, String> _files = {
  'image/png': 'photo.png',
  'image/gif': 'moving.gif',
  'image/heic': 'phone.heic',
  'image/svg+xml': 'drawing.svg',
  'audio/ogg': 'voice.ogg',
  'audio/mpeg': 'song.mp3',
  'audio/mp4': 'memo.m4a',
  'video/mp4': 'clip.mp4',
  'application/pdf': 'paper.pdf',
  'text/plain': 'notes.txt',
  'application/zip': 'archive.zip',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document':
      'letter.docx',
};

/// A model that claims to read everything, so that only the wire decides.
ModelInfo _all(String provider) => ModelInfo(
  ref: ModelRef(provider, 'some-model'),
  contextWindow: 100000,
  inputs: const {'text', 'image', 'audio', 'video', 'pdf'},
);

void main() {
  for (final info in knownProviderInfos) {
    group('${info.id}:', () {
      final provider = ProviderConfig(
        id: info.id,
        name: info.name,
        baseUrl: info.baseUrl,
        wire: info.wire,
      );
      final rules = MediaRules.of(info.wire, profileOf(provider));

      for (final MapEntry(key: type, value: name) in _files.entries) {
        test('$type is sent or named, never dropped', () async {
          // Its own content, to be found again in the body.
          final part = MediaPart(
            mimeType: type,
            name: name,
            blob: blob(name, 'content of $name'),
          );
          final content = base64Encode(utf8.encode('content of $name'));
          for (final isResult in [false, true]) {
            final model = _all(info.id);
            final sent = jsonEncode(
              await body(
                callTo(
                  info.id,
                  'some-model',
                  ask(
                    [model.ref],
                    messages: [
                      if (isResult) ...[
                        ...conversation().take(2),
                        LlmMessage(LlmRole.tool, [
                          ToolResultPart(
                            callId: 'call|1',
                            toolName: 'read_file',
                            parts: [const TextPart('Here'), part],
                          ),
                        ]),
                      ] else
                        LlmMessage(LlmRole.user, [part, const TextPart('?')]),
                    ],
                  ),
                  knownAs: model,
                ),
              ),
            );
            expect(sent.contains(content), rules.accepts(part));
            expect(
              sent.contains('Attachment \\"$name\\" left out'),
              !rules.accepts(part),
              reason: 'in a ${isResult ? 'tool result' : 'message'}: $sent',
            );
          }
        });
      }

      test('the catalog promises only what can be sent', () {
        final router = callTo(
          info.id,
          'some-model',
          ask([ModelRef(info.id, 'some-model')]),
        );
        expect(router.model.fileTypes, rules.types);
      });
    });
  }

  JsonMap userPart(JsonMap json, String type) => json
      .objects('messages')
      .last
      .objects('content')
      .singleWhere((part) => part['type'] == type);

  Future<JsonMap> sentTo(String id, String model, MediaPart part) => body(
    callTo(
      id,
      model,
      ask(
        [ModelRef(id, model)],
        messages: [
          LlmMessage(LlmRole.user, [part, const TextPart('?')]),
        ],
      ),
      knownAs: _all(id),
    ),
  );

  test('OpenAI does not count a picture in its full size', () async {
    final model = _all('openai');
    final picture = MediaPart(
      mimeType: 'image/png',
      blob: blob('photo.png', 'photo'),
    );
    final sent = await body(
      callTo(
        'openai',
        'some-model',
        ask(
          [model.ref],
          messages: [
            LlmMessage(LlmRole.user, [picture]),
          ],
        ),
        knownAs: model,
      ),
    );
    expect(jsonEncode(sent), contains('"detail":"high"'));
  });

  test('Mistral gets a PDF as the address of a document', () async {
    final json = await sentTo(
      'mistral',
      'mistral-large-4',
      MediaPart(
        mimeType: 'application/pdf',
        name: 'a.pdf',
        blob: blob('a', 'x'),
      ),
    );
    expect(userPart(json, 'document_url'), {
      'type': 'document_url',
      'document_url': 'data:application/pdf;base64,eA==',
      'document_name': 'a.pdf',
    });
  });

  test('Mistral gets sound as bare base64, others with its format', () async {
    final part = MediaPart(mimeType: 'audio/mpeg', blob: blob('a', 'x'));
    expect(
      userPart(
        await sentTo('mistral', 'voxtral', part),
        'input_audio',
      )['input_audio'],
      'eA==',
    );
    expect(
      userPart(
        await sentTo('openrouter', 'x/y', part),
        'input_audio',
      )['input_audio'],
      {'data': 'eA==', 'format': 'mp3'},
    );
  });

  test(
    'Gemini gets the voice note of an iPhone under a type it knows',
    () async {
      final json = await sentTo(
        'gemini',
        'gemini-3.8-flash',
        MediaPart(mimeType: 'audio/mp4', blob: blob('a', 'x')),
      );
      expect(jsonEncode(json), contains('"mimeType":"audio/m4a"'));
    },
  );

  group('what the bundled catalog says about real models:', () {
    ModelInfo known(String provider, String model) =>
        callTo(provider, model, ask([ModelRef(provider, model)])).model;
    MediaPart file(String type) => MediaPart(
      mimeType: type,
      blob: const BlobRef(path: '', sha256: '', bytes: 0),
    );

    test('OpenAI models that hear do not through the Responses API', () {
      final model = known('openai', 'gpt-6.3-astra');
      expect(model.isEstimate, isFalse);
      expect(model.reads(file('audio/mpeg')), isFalse);
      expect(model.reads(file('application/pdf')), isTrue);
    });

    test('Mistral reads PDF files', () {
      final model = known('mistral', 'mistral-large-4');
      expect(model.reads(file('application/pdf')), isTrue);
    });

    test('Bedrock has no part for video here', () {
      for (final provider in ['bedrock', 'openrouter', 'nous']) {
        final models = callTo(provider, 'x', ask([ModelRef(provider, 'x')]));
        expect(models.model.inputs, isNot(contains('video')));
      }
    });

    test('a text is never a file for a model', () {
      final model = known('gemini', 'gemini-3.8-flash');
      expect(model.reads(file('text/plain')), isFalse);
      expect(model.reads(file('audio/ogg')), isTrue);
      expect(model.reads(file('image/gif')), isFalse);
    });
  });
}
