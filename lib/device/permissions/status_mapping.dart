/// What the answers of the plugins mean. Pure functions, one per source.
library;

import 'package:device_calendar_plus/device_calendar_plus.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;
import 'package:geolocator/geolocator.dart';

/// Write-only access of iOS 17 does not let the app read, and the system still
/// offers full access, so it counts as not asked. Android reports `denied` only
/// after a permanent refusal.
PermissionState calendarState(CalendarPermissionStatus status) =>
    switch (status) {
      CalendarPermissionStatus.granted => PermissionState.granted,
      CalendarPermissionStatus.writeOnly ||
      CalendarPermissionStatus.notDetermined => PermissionState.notAsked,
      CalendarPermissionStatus.denied ||
      CalendarPermissionStatus.restricted => PermissionState.denied,
    };

/// `denied` is what Android answers after one refusal, when it would ask once
/// more. A check keeps that as not asked; the refusal of a request counts.
PermissionState contactsState(
  book.PermissionStatus status, {
  required bool isAnswer,
}) => switch (status) {
  book.PermissionStatus.granted => PermissionState.granted,
  book.PermissionStatus.limited => PermissionState.limited,
  book.PermissionStatus.notDetermined => PermissionState.notAsked,
  book.PermissionStatus.denied =>
    isAnswer ? PermissionState.denied : PermissionState.notAsked,
  book.PermissionStatus.permanentlyDenied ||
  book.PermissionStatus.restricted => PermissionState.denied,
};

/// Both platforms answer a check with `denied` while nobody was asked.
PermissionState locationState(
  LocationPermission permission, {
  required bool isAnswer,
  required bool isApproximate,
}) => switch (permission) {
  LocationPermission.whileInUse || LocationPermission.always =>
    isApproximate ? PermissionState.limited : PermissionState.granted,
  LocationPermission.denied =>
    isAnswer ? PermissionState.denied : PermissionState.notAsked,
  LocationPermission.deniedForever => PermissionState.denied,
  LocationPermission.unableToDetermine => PermissionState.notAsked,
};

/// The answers of the scanner: 0 not asked, 1 allowed, anything else not.
/// Android cannot tell a refusal from a question never asked.
PermissionState cameraState(
  int state, {
  required bool isAnswer,
  required bool isAndroid,
}) => switch (state) {
  0 => PermissionState.notAsked,
  1 => PermissionState.granted,
  _ =>
    isAndroid && !isAnswer ? PermissionState.notAsked : PermissionState.denied,
};

/// Where fc_native says the system has no such permission, it never asks.
PermissionState nativeState(DevicePermission permission) =>
    switch (permission) {
      DevicePermission.granted ||
      DevicePermission.unsupported => PermissionState.granted,
      DevicePermission.limited => PermissionState.limited,
      DevicePermission.denied => PermissionState.denied,
      DevicePermission.notDetermined => PermissionState.notAsked,
    };

PermissionState noticeState(NoticePermission permission) =>
    switch (permission) {
      NoticePermission.granted => PermissionState.granted,
      NoticePermission.denied => PermissionState.denied,
      NoticePermission.notDetermined => PermissionState.notAsked,
    };
