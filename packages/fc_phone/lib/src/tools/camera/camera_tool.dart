import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../../phone/pictures.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/incoming.dart';
import '../support/output.dart';
import '../support/schema.dart';
import 'camera_words.dart';

/// The camera and the photo library.
final class CameraTool extends PhoneTool {
  const CameraTool();

  static const int _maxSize = 1600;
  static const int _maxCodes = 20;

  /// In seconds. The camera of iOS takes no longer ones either.
  static const int _maxVideo = 600;

  /// Room for the longest one in the quality of today's cameras.
  static const int _maxVideoBytes = 4 << 30;
  static const String _folder = 'photos';

  static List<String> _actions(Phone phone) => [
    if (phone.abilities.contains(PhoneAbility.camera)) ...[
      'take',
      'snap',
      'scan',
      'read_code',
    ],
    if (phone.abilities.contains(PhoneAbility.photos)) ...['photos', 'pick'],
  ];

  @override
  HostTool? offer(Phone phone) {
    final actions = _actions(phone);
    if (actions.isEmpty) return null;
    // Picking needs no permission, so only both refusals take the tool away.
    final refusals = [
      if (actions.contains('take')) refusalOf(phone, PhoneAbility.camera),
      if (actions.contains('photos')) refusalOf(phone, PhoneAbility.photos),
    ];
    final isAvailable =
        actions.contains('pick') || refusals.any((refusal) => refusal == null);
    return HostTool(
      isAvailable: isAvailable,
      unavailableReason: isAvailable ? null : refusals.nonNulls.join(' '),
      actionRisks: const {
        'take': ToolRisk.write,
        'snap': ToolRisk.readPrivate,
        'scan': ToolRisk.write,
        'read_code': ToolRisk.read,
        'photos': ToolRisk.readPrivate,
        'pick': ToolRisk.write,
      },
      actions: const {
        'photos': HostAction(needsScreen: false),
        'read_code': HostAction(needsScreen: false),
      },
      isOwnerOnly: true,
      descriptor: ToolDescriptor(
        name: 'camera',
        toolset: 'camera',
        risk: ToolRisk.write,
        hasUntrustedOutput: true,
        needsForeground: true,
        // The longest video, and time to begin.
        timeout: const Duration(minutes: 20),
        pathArguments: const ['path'],
        description:
            'Pictures; you see them and they are saved in the workspace. '
            'take: the user takes a photo. snap: the camera takes one by '
            'itself. scan: the user points at a QR code or barcode. read_code: '
            'all codes in a picture of the workspace. photos: the newest of '
            'their library. pick: they choose. All but photos and read_code '
            'need the app on screen.',
        parameters: schema(
          {
            'action': action(actions),
            'side': choice(const ['back', 'front'], 'snap'),
            'video': boolean('take: a video instead'),
            'seconds': integer('take: the longest a video may be, to 600'),
            'limit': integer('photos, pick: 1 to 5, default 1'),
            'original': boolean(
              'pick: the files as they are, to upload or send in full size; '
              'you do not see them',
            ),
            'path': string('read_code: the picture'),
          },
          required: ['action'],
        ),
      ),
    );
  }

  @override
  Future<ToolResult> run(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    final limit = args.integer('limit', min: 1, max: 5) ?? 1;
    switch (action) {
      case 'take':
        final isVideo = args.flag('video') ?? false;
        final longest = _longest(args);
        await request.need(PhoneAbility.camera);
        final taken = await request.wait(
          request.phone.camera.letUserTake(
            isVideo: isVideo,
            maxLength: longest == null ? null : Duration(seconds: longest),
            maxSize: _maxSize,
          ),
          discard: _discardOne,
        );
        return _pictures(
          request,
          [?taken],
          stem: isVideo ? 'video' : 'photo',
          none: 'The user closed the camera without taking anything.',
          maxBytes: isVideo ? _maxVideoBytes : maxIncomingBytes,
        );
      case 'snap':
        final side = args.choice('side', const ['back', 'front'], 'back');
        await request.need(PhoneAbility.camera);
        final taken = await request.wait(
          request.phone.camera.snap(
            askedBy: request.askedBy,
            side: CameraSide.values.byName(side),
            maxSize: _maxSize,
            cancel: request.cancel,
          ),
          discard: _discardOne,
        );
        return _pictures(request, [taken], stem: 'photo', none: '');
      case 'scan':
        await request.need(PhoneAbility.camera);
        final code = await request.wait(
          request.phone.camera.scan(cancel: request.cancel),
        );
        if (code == null) {
          return const ToolResult(
            text: 'The user closed the scanner without scanning a code.',
          );
        }
        return answer({'text': cut(code.text, 4000), 'format': code.format});
      case 'read_code':
        final picture = request.workspace.existingFile(
          args.require('path', max: 1024),
        );
        final found = await request.wait(
          request.phone.camera.readCodes(picture),
        );
        if (found.isEmpty) {
          return const ToolResult(text: 'No code was found in this picture.');
        }
        return answer({
          'codes': [
            for (final code in found.take(_maxCodes))
              withoutNulls({
                'text': cut(code.text, 4000),
                'format': code.format,
              }),
          ],
          if (found.length > _maxCodes) 'more': found.length - _maxCodes,
        });
      case 'photos':
        await request.need(PhoneAbility.photos);
        final latest = await request.wait(
          request.phone.photos.latest(limit: limit, maxSize: _maxSize),
          discard: _discardAll,
        );
        return _pictures(
          request,
          latest,
          stem: 'photo',
          none: 'There are no photos, or the app may see none of them.',
          note: request.seesOnlyPart(PhoneAbility.photos)
              ? 'The user shares only some photos with the app. There can be '
                    'newer ones.'
              : null,
        );
      default:
        final original = args.flag('original') ?? false;
        final picked = await request.wait(
          request.phone.photos.pick(
            limit: limit,
            maxSize: _maxSize,
            original: original,
          ),
          discard: _discardAll,
        );
        return _pictures(
          request,
          picked,
          stem: 'photo',
          none: 'The user closed the picker without choosing.',
          isOriginal: original,
          note: original
              ? 'These are the original files, which can say where they were '
                    'taken. You have not seen them.'
              : null,
        );
    }
  }

  /// The most seconds of a video, when the agent said how many.
  static int? _longest(Arguments args) => args.flag('video') ?? false
      ? args.integer('seconds', min: 1, max: _maxVideo)
      : null;

  static void _discardOne(PhoneFile? file) {
    if (file != null) WorkspaceFolder.discard(file);
  }

  static void _discardAll(List<PhoneFile> files) =>
      files.forEach(WorkspaceFolder.discard);

  Future<ToolResult> _pictures(
    ToolRequest request,
    List<PhoneFile> files, {
    required String stem,
    required String none,
    String? note,
    bool isOriginal = false,
    int maxBytes = maxIncomingBytes,
  }) async {
    if (files.isEmpty) return ToolResult(text: none);
    final taken = await takeIn(
      request,
      files,
      folder: _folder,
      stem: stem,
      maxBytes: maxBytes,
      // They can be huge, and in a format that no model reads.
      isLookedAt: !isOriginal,
    );
    final isReduced =
        !isOriginal &&
        files.any((file) => max(file.width ?? 0, file.height ?? 0) == _maxSize);
    final notes = [
      ?note,
      if (isReduced)
        'Made smaller, to $_maxSize pixels. pick with original gives a photo '
            'as it is.',
    ];
    return ToolResult(
      text: canonicalJson({
        'files': taken.files,
        if (notes.isNotEmpty) 'note': notes.join(' '),
      }),
      media: taken.media,
    );
  }

  @override
  Future<ToolActionSummary> describe(ToolRequest request) async {
    final args = request.arguments;
    final action = args.choice('action', _actions(request.phone));
    final limit = args.integer('limit', min: 1, max: 5) ?? 1;
    final say = request.say;
    final pictures = picturesLine(say, limit);
    final isVideo = args.flag('video') ?? false;
    final side = args.choice('side', const ['back', 'front'], 'back');
    return switch (action) {
      'take' => card(
        say,
        isVideo
            ? say('Ask you to take a video')
            : say('Ask you to take a photo'),
        operation: action,
        explanation: say('The camera opens. You take it, or close the camera.'),
        lines: [
          if (_longest(args) case final seconds?)
            say('At most {count} seconds', {'count': seconds}),
        ],
        always: (scope: 'take', label: say('asking you to take a photo')),
      ),
      // What is in front of the lens is different every time.
      'snap' => card(
        say,
        say('Take a photo by itself'),
        operation: action,
        explanation: say(
          'The phone takes the photo without you, and the agent '
          'sees it.',
        ),
        lines: [cameraLine(say, CameraSide.values.byName(side))],
        canBeUndone: false,
      ),
      'scan' => card(
        say,
        say('Scan a code'),
        operation: action,
        explanation: say(
          'The camera opens. You point it at a code, or close it.',
        ),
        always: (scope: 'scan', label: say('asking you to scan a code')),
      ),
      'read_code' => card(
        say,
        say('Read a code in a picture'),
        operation: action,
        explanation: say('It reads a picture of its workspace.'),
        files: [args.require('path', max: 1024)],
        always: (scope: 'read_code', label: say('reading codes in pictures')),
      ),
      'photos' => card(
        say,
        say('See your newest photos'),
        operation: action,
        explanation: say(
          'It sees the photos you took last, without you choosing.',
        ),
        lines: [pictures],
        always: (scope: 'photos', label: say('looking at your newest photos')),
      ),
      // It says more about the photo than anybody sees in it.
      _ when args.flag('original') ?? false => card(
        say,
        say('Ask you for original photos'),
        operation: action,
        explanation: say(
          'You choose, or close the photos. It gets the files as they are, in '
          'full size. They can say where and when a photo was taken.',
        ),
        lines: [pictures],
        always: (
          scope: 'pick original',
          label: say('asking you for original photos'),
        ),
      ),
      _ => card(
        say,
        say('Ask you for photos'),
        operation: action,
        explanation: say('You choose what it sees, or close the photos.'),
        lines: [pictures],
        always: (scope: 'pick', label: say('asking you for photos')),
      ),
    };
  }
}
