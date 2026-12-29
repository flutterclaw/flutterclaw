import 'package:fc_client/fc_client.dart';

import '../../words/words.dart';
import 'delivery.dart';

/// What routines wait for, in the words of the user.
extension TriggerWords on Words {
  /// "When example.com changes", "When you arrive at Home".
  String trigger(RoutineTrigger trigger) => switch (trigger) {
    PageChanges(:final url, :final text) => _changes(_hostOf(url), text),
    FileChanges(:final path, :final text) => _changes(path, text),
    MailComes(from: null, text: null) => routinesOnMail,
    MailComes(from: null, :final text?) => routinesOnMailWith(text),
    MailComes(:final from?, text: null) => routinesOnMailFrom(from),
    MailComes(:final from?, :final text?) => routinesOnMailFromWith(from, text),
    MessageComes(channel: null, text: null) => routinesOnMessage,
    MessageComes(channel: null, :final text?) => routinesOnMessageWith(text),
    MessageComes(:final channel?, text: null) => routinesOnMessageIn(
      messenger(channel),
    ),
    MessageComes(:final channel?, :final text?) => routinesOnMessageInWith(
      messenger(channel),
      text,
    ),
    PlaceCrosses(:final name, way: PlaceWay.arrive) =>
      name.isEmpty ? routinesOnArriveSomewhere : routinesOnArrive(name),
    PlaceCrosses(:final name, way: PlaceWay.leave) =>
      name.isEmpty ? routinesOnLeaveSomewhere : routinesOnLeave(name),
    PlaceCrosses(:final name) =>
      name.isEmpty ? routinesOnBothSomewhere : routinesOnBoth(name),
    ChargingBegins() => routinesOnCharger,
    WebhookCalls() => routinesOnWebhook,
    RoutineEnds(:final name?) => routinesOnAfter(name),
    RoutineEnds() => routinesOnAfterAnother,
  };

  String _changes(String what, String? text) =>
      text == null ? routinesOnChange(what) : routinesOnText(text, what);

  static String _hostOf(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host.replaceFirst(RegExp(r'^www\.'), '');
  }

  /// "200 m", "5 km".
  String distance(double meters) => meters < 1000
      ? routinesMeters(number(meters.round()))
      : routinesKilometers(number(meters / 1000));
}
