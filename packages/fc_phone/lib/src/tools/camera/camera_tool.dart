import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../../phone/ability.dart';
import '../../phone/phone.dart';
import '../../phone/pictures.dart';
import '../phone_tool.dart';
import '../support/incoming.dart';
import '../support/output.dart';
import '../support/schema.dart';

/// The camera and the photo library.
final class CameraTool extends PhoneTool {
  const CameraTool();

  static const int _maxSize = 1600;
  static const String _folder = 'photos';

  static List<String> _actions(Phone phone) => [
    if (phone.abilities.contains(PhoneAbility.camera)) ...[
      'take',
      'snap',
      'scan',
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
        'photos': ToolRisk.readPrivate,
        'pick': ToolRisk.write,
      },
      descriptor: ToolDescriptor(
        name: 'camera',
        toolset: 'camera',
        risk: ToolRisk.write,
        hasUntrustedOutput: true,
        timeout: const Duration(minutes: 10),
        description:
            'Pictures; you see them and they are saved in the workspace. '
            'take: the user takes a photo. snap: the camera takes one by '
            'itself. scan: the user points at a QR code or barcode. photos: '
            'the newest of their library. pick: they choose. All but photos '
            'need the app on screen.',
        parameters: schema(
          {
            'action': action(actions),
            'side': choice(const ['back', 'front'], 'snap'),
            'video': boolean('take: a video instead'),
            'limit': integer('photos, pick: 1 to 5, default 1'),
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
    if (action != 'photos') request.needScreen('camera $action');
    final limit = args.integer('limit', min: 1, max: 5) ?? 1;
    switch (action) {
      case 'take':
        final isVideo = args.flag('video') ?? false;
        await request.need(PhoneAbility.camera);
        final taken = await request.wait(
          request.phone.camera.letUserTake(isVideo: isVideo, maxSize: _maxSize),
          discard: _discardOne,
        );
        return _pictures(
          request,
          [?taken],
          stem: isVideo ? 'video' : 'photo',
          none: 'The user closed the camera without taking anything.',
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
        final code = await request.wait(request.phone.camera.scan());
        if (code == null) {
          return const ToolResult(
            text: 'The user closed the scanner without scanning a code.',
          );
        }
        return answer({
          'text': cut(code.text, 4000),
          'format': code.format,
        }, summary: 'Code scanned');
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
        );
      default:
        final picked = await request.wait(
          request.phone.photos.pick(limit: limit, maxSize: _maxSize),
          discard: _discardAll,
        );
        return _pictures(
          request,
          picked,
          stem: 'photo',
          none: 'The user closed the picker without choosing.',
        );
    }
  }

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
  }) async {
    if (files.isEmpty) return ToolResult(text: none);
    final taken = await takeIn(request, files, folder: _folder, stem: stem);
    return ToolResult(
      text: canonicalJson({'files': taken.files}),
      media: taken.media,
      summary: taken.files.length == 1 ? 'Picture' : 'Pictures',
    );
  }
}
