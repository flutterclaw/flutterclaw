import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/everyday.dart';
import '../../phone/phone.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import '../support/schema.dart';
import '../web/sound_sources.dart';
import '../web/web_addresses.dart';

/// Sound: playing, speaking, the keys of whatever plays, and the volume.
final class MediaTool extends PhoneTool {
  MediaTool({WebAddresses? addresses, this._find})
    : _addresses = addresses ?? WebAddresses();

  /// Only to ask one for sound can switch something in the home of the user.
  final WebAddresses _addresses;

  /// Replaced in tests, which must not reach the internet.
  final SoundFinder? _find;
  late final SoundSources _sources = SoundSources(_addresses);

  static const Map<String, MediaKey> _keys = {
    'pause': MediaKey.pause,
    'resume': MediaKey.play,
    'next': MediaKey.next,
    'previous': MediaKey.previous,
    'stop': MediaKey.stop,
  };

  static const List<String> _actions = [
    'play',
    'play_url',
    'speak',
    'pause',
    'resume',
    'next',
    'previous',
    'stop',
    'seek',
    'status',
    'volume',
  ];

  /// iOS does not have the keys of other apps, and what the app plays itself is
  /// one piece.
  static const Set<String> _onlyAndroid = {'next', 'previous'};
  static const String _onAndroid =
      'pause, resume, next, previous and stop act on whatever app is playing; '
      'seek jumps in what play or play_url started, and status tells '
      'where that is; volume reads or sets it.';
  static const String _onApple =
      'pause, resume, stop and seek act on what play or play_url started, and '
      'status tells where that is; '
      'volume reads or sets how loud that is. iOS lets no app control the '
      'sound of others or the volume of the phone.';

  @override
  HostTool? offer(Phone phone) {
    if (!phone.abilities.contains(PhoneAbility.media)) return null;
    final isAndroid = phone.facts.isAndroid;
    return HostTool(
      actionRisks: {
        for (final name in _actions)
          name: switch (name) {
            'play_url' => ToolRisk.outbound,
            'status' => ToolRisk.read,
            _ => ToolRisk.write,
          },
      },
      isOwnerOnly: true,
      addressArgument: 'url',
      recipients: const {'play_url': HostRecipient.source('url')},
      descriptor: ToolDescriptor(
        name: 'media',
        toolset: 'phone',
        risk: ToolRisk.outbound,
        timeout: const Duration(minutes: 10),
        pathArguments: const ['path'],
        description:
            'Sound on this phone. play a file of the workspace, play_url a '
            'web address, speak text aloud; '
            '${isAndroid ? _onAndroid : _onApple}',
        parameters: schema(
          {
            'action': action([
              for (final name in _actions)
                if (isAndroid || !_onlyAndroid.contains(name)) name,
            ]),
            'path': string('play'),
            'url': string('play_url'),
            'title': string(),
            'artist': string(),
            'text': string('speak'),
            'language': string('speak: such as de-DE'),
            'seconds': integer('seek: from the start'),
            'level': integer('volume: 0 to 100'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    final player = request.phone.player;
    if (_keys[action] case final key?) {
      await request.need(PhoneAbility.media);
      await request.wait(player.press(key));
      return _now(request, otherwise: 'Done.');
    }
    switch (action) {
      case 'seek':
        final place = _place(args);
        await request.need(PhoneAbility.media);
        await request.wait(player.seek(place));
        return _now(request, otherwise: 'Done.');
      case 'status':
        await request.need(PhoneAbility.media);
        return _now(
          request,
          otherwise:
              'Nothing that play or play_url started is playing. What other '
              'apps play cannot be seen.',
        );
      case 'volume':
        final level = args.integer('level', min: 0, max: 100);
        await request.need(PhoneAbility.media);
        final wanted = level == null ? null : level / 100;
        final now = await request.wait(
          request.phone.facts.isAndroid
              ? player.volume(wanted)
              : player.ownVolume(wanted),
        );
        if (now == null) {
          throw const PhoneToolError(
            'This phone does not let apps read or change the volume.',
          );
        }
        return answer({'level': (now * 100).round()});
      case 'speak':
        final text = args.require('text', max: 4000);
        final language = args.text('language', max: 35);
        await request.need(PhoneAbility.media);
        await request.wait(
          player.speak(text, language: language, cancel: request.cancel),
        );
        return const ToolResult(text: 'Spoken.');
      default:
        final title = args.text('title', max: 200);
        final artist = args.text('artist', max: 200);
        final Uri source;
        if (action == 'play') {
          final path = args.require('path', max: 1024);
          source = Uri.file(request.workspace.existingFile(path));
        } else {
          final find = _find ?? _sources.find;
          source = await request.wait(find(_source(args), request.cancel));
        }
        await request.need(PhoneAbility.media);
        await request.wait(player.play(source, title: title, artist: artist));
        return _now(request, otherwise: 'Playing.');
    }
  }

  /// Where the sound of the app is, or [otherwise] when there is none, as after
  /// a key that went to another app.
  static Future<ToolResult> _now(
    ToolRequest request, {
    required String otherwise,
  }) async {
    final now = await request.wait(request.phone.player.now());
    if (now == null) return ToolResult(text: otherwise);
    return answer({
      'state': now.isLoading
          ? 'loading'
          : now.isPlaying
          ? 'playing'
          : 'paused',
      'title': cut(now.title, 200),
      'position_seconds': now.place.inSeconds,
      'duration_seconds': now.length?.inSeconds,
    });
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions);
    final say = request.say;
    final playing = (scope: 'control', label: say('controlling playback'));
    if (_keys.containsKey(action)) {
      return card(
        say,
        switch (action) {
          'pause' => say('Pause what is playing'),
          'resume' => say('Continue playing'),
          'next' => say('Play the next track'),
          'previous' => say('Play the previous track'),
          _ => say('Stop what is playing'),
        },
        operation: action,
        explanation: request.phone.facts.isAndroid
            ? say('This is for whatever app is playing.')
            : say('This is for what FlutterClaw itself plays.'),
        canBeUndone: true,
        always: playing,
      );
    }
    final names = [
      detail(
        say,
        args.text('title', max: 200),
        (text) => say('Title: {text}', {'text': text}),
      ),
      detail(
        say,
        args.text('artist', max: 200),
        (text) => say('Artist: {text}', {'text': text}),
      ),
    ];
    switch (action) {
      case 'seek':
        return card(
          say,
          say('Jump to another place in what plays'),
          operation: action,
          explanation: say('This is for what FlutterClaw itself plays.'),
          lines: [
            say('{count} seconds from the start', {
              'count': _place(args).inSeconds,
            }),
          ],
          canBeUndone: true,
          always: playing,
        );
      case 'status':
        return card(
          say,
          say('See what plays'),
          operation: action,
          explanation: say('This is for what FlutterClaw itself plays.'),
          canBeUndone: true,
          always: playing,
        );
      case 'volume':
        final level = args.integer('level', min: 0, max: 100);
        return card(
          say,
          level == null ? say('See the volume') : say('Change the volume'),
          operation: action,
          explanation: request.phone.facts.isAndroid
              ? say('This is the volume for music and videos.')
              : say(
                  'This is for what FlutterClaw itself plays. The volume of '
                  'the phone stays as it is.',
                ),
          lines: [
            if (level != null) say('{count}%', {'count': level}),
          ],
          canBeUndone: true,
          always: playing,
        );
      case 'speak':
        return card(
          say,
          say('Say something aloud'),
          operation: action,
          explanation: say('The phone reads this text aloud.'),
          body: args.require('text', max: 4000),
          canBeUndone: false,
          always: (scope: 'speak', label: say('saying something aloud')),
        );
      case 'play':
        return card(
          say,
          say('Play a file'),
          operation: action,
          explanation: say('It plays a file of its workspace.'),
          files: [args.require('path', max: 1024)],
          lines: names,
          canBeUndone: true,
          always: playing,
        );
      default:
        final address = _source(args);
        return card(
          say,
          say('Play something from the web'),
          operation: action,
          explanation: say('The phone loads this address and plays it.'),
          site: address.authority,
          lines: [
            say('Address: {address}', {'address': address}),
            ...names,
          ],
          always: (
            scope: 'play ${address.origin}',
            label: say('playing from {site}', {'site': address.authority}),
          ),
        );
    }
  }

  @override
  Future<void> close() async {
    if (_find == null) _sources.close();
  }

  static Duration _place(Arguments args) {
    final seconds = args.integer('seconds', min: 0, max: 24 * 60 * 60);
    if (seconds == null) {
      throw const PhoneToolError('seek needs "seconds", from the start.');
    }
    return Duration(seconds: seconds);
  }

  static Uri _source(Arguments args) {
    final address = Uri.tryParse(args.require('url', max: 2000));
    if (address == null ||
        !const {'http', 'https'}.contains(address.scheme) ||
        address.host.isEmpty ||
        address.userInfo.isNotEmpty) {
      throw const PhoneToolError('"url" must be an http or https address.');
    }
    return address;
  }
}
