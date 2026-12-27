import 'dart:io';
import 'dart:math';

import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/encoded_file.dart';
import '../../phone/phone_error.dart';
import '../../phone/pictures.dart';
import '../../tools/camera/camera_words.dart';
import '../lending_failure.dart';
import 'fitting_photos.dart';
import 'openclaw_desk.dart';

/// `camera.*` and `photos.latest`.
final class OpenClawPictures {
  const OpenClawPictures(this._desk);

  /// So that the base64 text of a picture stays below 5 MiB.
  static const int _maxPictureBytes = 5 * 1024 * 1024 * 3 ~/ 4 - 3;
  static const int _maxClipBytes = 18 * 1024 * 1024;

  /// Time for the user to see that a picture will be taken, and to stop it.
  static const Duration _warning = Duration(seconds: 3);

  final OpenClawDesk _desk;

  void offer(Offer offer) {
    offer(NodeOperations.cameraList, LentAction.takePicture, _list);
    offer(NodeOperations.cameraSnap, LentAction.takePicture, _snap);
    offer(NodeOperations.cameraClip, LentAction.film, _clip);
    offer(NodeOperations.photosLatest, LentAction.readPhotos, _latest);
  }

  /// Which cameras there are is not worth a question to the user, and the
  /// command is only there while they lend the camera.
  Future<CameraDevices> _list(NoParams _, NodeInvocation invocation) async {
    try {
      final sides = await invocation.cancel.race(_desk.phone.camera.sides());
      return CameraDevices([
        for (final side in CameraSide.values)
          if (sides.contains(side))
            (
              id: side.name,
              name: side == CameraSide.front ? 'Front camera' : 'Back camera',
              position: side.name,
              deviceType: 'builtInWideAngleCamera',
            ),
      ]);
    } on PhoneUnavailable catch (error) {
      throw NodeCommandException.unavailable(error.message);
    } on PhoneFailed catch (error) {
      throw NodeCommandException.unavailable(error.message);
    }
  }

  Future<CameraSide> _side(CameraFacing? facing, String? deviceId) async {
    if (deviceId != null) {
      return CameraSide.values.asNameMap()[deviceId] ??
          (throw const NodeCommandException.invalid(
            'unknown camera deviceId. Run camera.list to see which there are.',
          ));
    }
    if (facing != null) return CameraSide.values.byName(facing.name);
    final sides = await _desk.phone.camera.sides();
    return sides.contains(CameraSide.front) ? CameraSide.front : .back;
  }

  Future<CameraPhoto> _snap(
    CameraSnap params,
    NodeInvocation invocation,
  ) => _desk.pass(
    NodeArea.camera,
    invocation,
    LentAction.takePicture,
    (_, cancel) async {
      final file = await _desk.phone.camera.snap(
        askedBy: _desk.askedBy,
        side: await _side(params.facing, params.deviceId),
        maxSize: min(params.maxWidth, 4096),
        quality: min(params.quality, 0.95),
        delay: params.delay > _warning ? params.delay : _warning,
        cancel: cancel,
      );
      final base64 = await _take(
        file,
        _maxPictureBytes,
        (size) =>
            'camera picture is $size bytes; max is $_maxPictureBytes bytes. '
            'Reduce maxWidth or quality and retry.',
      );
      return CameraPhoto(
        base64: base64,
        width: file.width ?? 0,
        height: file.height ?? 0,
      );
    },
    detail: _sideAsked(params.facing, params.deviceId),
    describe: (_) async =>
        cameraLine(_desk.say, await _side(params.facing, params.deviceId)),
  );

  Future<CameraVideo> _clip(CameraClip params, NodeInvocation invocation) =>
      _desk.pass(
        NodeArea.camera,
        invocation,
        LentAction.film,
        (_, cancel) async {
          final file = await _desk.phone.camera.film(
            askedBy: _desk.askedBy,
            duration: params.duration,
            side: await _side(params.facing, params.deviceId),
            withSound: params.includeAudio,
            cancel: cancel,
          );
          final base64 = await _take(
            file,
            _maxClipBytes,
            (size) =>
                'camera clip is $size bytes; max is $_maxClipBytes bytes. '
                'Reduce durationMs and retry.',
          );
          return CameraVideo(
            base64: base64,
            duration: file.duration ?? params.duration,
            hasAudio: params.includeAudio,
          );
        },
        detail: _film(params, _sideAsked(params.facing, params.deviceId)),
        describe: (_) async => _film(
          params,
          cameraLine(_desk.say, await _side(params.facing, params.deviceId)),
        ),
      );

  /// As long as nothing has told which cameras there are.
  String? _sideAsked(CameraFacing? facing, String? deviceId) {
    final known = CameraSide.values.asNameMap()[deviceId ?? facing?.name];
    return known == null ? deviceId : cameraLine(_desk.say, known);
  }

  String? _film(CameraClip params, String? side) {
    final say = _desk.say;
    final millis = params.duration.inMilliseconds;
    return cardLines([
      side,
      say('{count} s', {'count': millis / 1000}),
      if (params.includeAudio) say('With sound') else say('Without sound'),
    ]);
  }

  /// [file] as base64. It is deleted whatever happens.
  Future<String> _take(
    PhoneFile file,
    int most,
    String Function(int size) tooLarge,
  ) async {
    try {
      final size = await File(file.path).length();
      if (size > most) {
        throw NodeCommandException('PAYLOAD_TOO_LARGE', tooLarge(size));
      }
      return await encodedFile(file.path);
    } on FileSystemException {
      throw const PhoneFailed('The recording could not be read.');
    } finally {
      await discard(file);
    }
  }

  Future<LibraryPhotos> _latest(PhotosQuery query, NodeInvocation invocation) =>
      _desk.pass(
        NodeArea.photos,
        invocation,
        LentAction.readPhotos,
        (_, cancel) => fittingPhotos(_desk.phone.photos, query, cancel),
        detail: picturesLine(_desk.say, query.limit),
      );
}
