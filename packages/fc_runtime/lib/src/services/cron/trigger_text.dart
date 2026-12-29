import 'package:fc_core/fc_core.dart';

import '../../api/cron.dart';

/// A short description of a trigger, such as `When example.com/news changes`.
String describeTrigger(CronTrigger trigger, Phrases say) => switch (trigger) {
  PageChanged(:final url, :final every, :final text) => _looks(
    say('When {page} changes', {'page': shownPage(url)}),
    every,
    text,
    say,
  ),
  FileChanged(:final path, :final every, :final text) => _looks(
    say('When the file {file} changes', {'file': path}),
    every,
    text,
    say,
  ),
  MailCame(:final account, :final from, :final every, :final text) => _joined([
    say('When an email comes'),
    if (from != null) say('from {name}', {'name': from}),
    if (text != null) say('with “{text}” in the subject', {'text': text}),
    if (account != null) say('to {address}', {'address': account}),
    say('looks every {length}', {'length': say.length(every)}),
  ], say),
  WebhookCame() => say('When a program calls its webhook'),
  MessageCame(:final channel, :final chat, :final text) => _joined([
    say('When a message comes'),
    if (channel != null) say('in {messenger}', {'messenger': channel}),
    if (chat != null) say('in the chat {chat}', {'chat': chat}),
    if (text != null) say('with “{text}”', {'text': text}),
  ], say),
  PlaceCrossed(isLeaving: false) => say('When you arrive at {place}', {
    'place': _placeOf(trigger),
  }),
  PlaceCrossed() => say('When you leave {place}', {'place': _placeOf(trigger)}),
  ChargerConnected() => say('When the phone starts to charge'),
};

/// The address of a page without what nobody reads.
String shownPage(Uri url) {
  final path = url.path == '/' ? '' : url.path;
  final query = url.hasQuery ? '?${url.query}' : '';
  final port = url.hasPort ? ':${url.port}' : '';
  return '${url.host}$port$path$query';
}

String _looks(String what, Duration every, String? text, Phrases say) =>
    _joined([
      what,
      if (text != null) say('with “{text}”', {'text': text}),
      say('looks every {length}', {'length': say.length(every)}),
    ], say);

String _joined(List<String> parts, Phrases say) => say.list(parts);

String _placeOf(PlaceCrossed trigger) => trigger.name.isNotEmpty
    ? trigger.name
    : '${trigger.latitude.toStringAsFixed(4)}, '
          '${trigger.longitude.toStringAsFixed(4)}';
