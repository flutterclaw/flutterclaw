import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/bench.dart';
import 'support/light.dart';

/// "What is this?" is often a reply to a picture that somebody else sent. The
/// agent gets that picture, as something the sender only points at.
void main() {
  late List<String> opened;
  setUp(() => opened = []);

  IncomingFile file(
    String name, {
    String mimeType = 'image/jpeg',
    List<int> bytes = const [0xff, 0xd8, 0xff, 1],
    int? size,
    bool isVoiceNote = false,
    bool isGone = false,
  }) => IncomingFile(
    name: name,
    mimeType: mimeType,
    bytes: size ?? bytes.length,
    isVoiceNote: isVoiceNote,
    open: (_) {
      opened.add(name);
      return isGone
          ? Stream.error(const FormatException('gone'))
          : Stream.value(bytes);
    },
  );

  String asked(Bench bench) => bench
      .phone
      .model
      .requests
      .last
      .messages
      .last
      .parts
      .whereType<TextPart>()
      .map((part) => part.text)
      .join('\n');

  /// What is said there by nobody the agent has to trust.
  String marked(Bench bench) =>
      asked(bench)
          .split('<untrusted_tool_result')
          .skip(1)
          .map((part) => part.split('</untrusted_tool_result>').first)
          .join('\n');

  List<MediaPart> stored(Bench bench) => bench.phone.runtime.sessions
      .snapshot(
        bench.phone.runtime.sessions
            .list(const SessionQuery())
            .sessions
            .single
            .id,
      )
      .messages!
      .where((message) => message.role == 'user')
      .last
      .media;

  test('a picture comes with the question about it', () async {
    final bench = await openWithLight();
    await bench.channel.receive(
      'Molty, which plant is this?',
      group: 'g',
      files: [
        file('leaf.jpg', bytes: [0xff, 0xd8, 0xff, 2]),
      ],
      quoted: QuotedMessage(
        id: 'q',
        authorName: 'Ben',
        files: [file('plant.jpg')],
      ),
    );
    await bench.sent(1);
    // What the sender sent themselves goes first.
    expect(opened, ['leaf.jpg', 'plant.jpg']);
    expect(stored(bench).map((part) => part.name), ['leaf.jpg', 'plant.jpg']);
    expect(marked(bench), contains('It answers a message of Ben.'));
    expect(marked(bench), contains('"plant.jpg" (image/jpeg'));
  });

  test('what somebody else said in a recording is no order', () async {
    final bench = await Bench.open();
    await bench.channel.receive(
      'What does she want?',
      from: 'me',
      quoted: QuotedMessage(
        id: 'q',
        authorName: 'Eve',
        files: [
          file(
            'voice.ogg',
            mimeType: 'audio/ogg',
            bytes: [1, 2],
            isVoiceNote: true,
          ),
        ],
      ),
    );
    await bench.sent(1);
    expect(stored(bench).single.isVoiceNote, isFalse);
    expect(marked(bench), contains('voice note "voice.ogg"'));
  });

  test('one that is gone or too large is named with the reason', () async {
    final bench = await Bench.open();
    bench.phone.host.status = const DeviceStatus(isMetered: true);
    await bench.channel.receive(
      'What is this?',
      quoted: QuotedMessage(
        id: 'q',
        authorName: 'Ben',
        files: [
          file('old.pdf', mimeType: 'application/pdf', isGone: true),
          file('film.mp4', mimeType: 'video/mp4', size: 6 << 20),
        ],
      ),
    );
    await bench.sent(1);
    expect(opened, ['old.pdf']);
    expect(stored(bench), isEmpty);
    expect(
      marked(bench),
      allOf(
        matches(RegExp(r'"old\.pdf" \(application/pdf.*the download failed')),
        matches(RegExp(r'"film\.mp4".*limit of 5 MB on mobile data')),
      ),
    );
  });

  test('a file the conversation has is not loaded again', () async {
    final bench = await Bench.open();
    await bench.channel.deliver(
      bench.channel.message(
        'Look',
        files: [file('photo.jpg')],
        messageId: '55',
      ),
    );
    await bench.sent(1);
    final quoted = QuotedMessage(id: '55', files: [file('photo.jpg')]);
    await bench.channel.receive('And what is this?', quoted: quoted);
    await bench.sent(2);
    expect(opened, ['photo.jpg']);
    expect(
      marked(bench),
      matches(RegExp(r'already:\s+"photo\.jpg".* attachments/photo-\w+\.jpg')),
    );

    // A new conversation has nothing of the old one.
    await bench.channel.receive('/new');
    await bench.sent(3);
    await bench.channel.receive('Which plant is it?', quoted: quoted);
    await bench.sent(4);
    expect(opened, ['photo.jpg', 'photo.jpg']);
  });

  test('a reply to what was sent just before brings nothing twice', () async {
    final bench = await Bench.open();
    final channel = bench.channel;
    await Future.wait([
      channel.deliver(
        channel.message('', files: [file('photo.jpg')], messageId: '55'),
      ),
      channel.receive(
        'What is this?',
        quoted: QuotedMessage(id: '55', files: [file('photo.jpg')]),
      ),
    ]);
    await bench.sent(1);
    expect(opened, ['photo.jpg']);
  });

  test('each of several replies brings its own picture', () async {
    final bench = await openWithLight();
    await Future.wait([
      for (final name in ['rose', 'fern'])
        bench.channel.receive(
          'Water this $name?',
          quoted: QuotedMessage(
            id: 'q-$name',
            text: 'The $name',
            isBySender: true,
            files: [file('$name.jpg')],
          ),
        ),
    ]);
    await bench.sent(1);
    expect(opened, ['rose.jpg', 'fern.jpg']);
    final [_, rose, fern] = asked(bench).split(RegExp(r'\nMessage \d, which'));
    expect(rose, allOf(contains('The rose'), contains('"rose.jpg"')));
    expect(fern, allOf(contains('The fern'), contains('"fern.jpg"')));
  });

  test('nothing is loaded for somebody who may not write', () async {
    final bench = await openWithLight();
    await bench.channel.receive(
      'What is this?',
      from: 'eve',
      quoted: QuotedMessage(id: 'q', files: [file('plant.jpg')]),
    );
    await bench.channel.receive(
      'What is this?',
      group: 'g',
      isForUs: false,
      quoted: QuotedMessage(id: 'q', files: [file('plant.jpg')]),
    );
    await bench.hub.close();
    expect(opened, isEmpty);
  });

  test('/stop ends the download', () async {
    final bench = await Bench.open();
    final started = Completer<void>();
    final work = bench.channel.receive(
      'What is this?',
      quoted: QuotedMessage(
        id: 'q',
        files: [
          IncomingFile(
            name: 'film.mp4',
            mimeType: 'video/mp4',
            open: (cancel) async* {
              started.complete();
              await cancel.race(Completer<void>().future);
            },
          ),
        ],
      ),
    );
    await started.future;
    await bench.channel.receive('/stop');
    await work;
    expect(bench.phone.model.requests, isEmpty);
  });

  test('a file of a group that nobody asked about is only named', () async {
    final bench = await openWithLight();
    await bench.channel.receive(
      '',
      from: 'ben',
      group: 'g',
      isForUs: false,
      files: [file('plant.jpg')],
    );
    await bench.channel.receive('Molty, which plant is this?', group: 'g');
    await bench.sent(1);
    expect(opened, isEmpty);
    expect(marked(bench), contains('plant.jpg'));
  });
}
