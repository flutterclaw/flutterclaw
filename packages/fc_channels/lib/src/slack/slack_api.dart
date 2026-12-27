import 'dart:convert';

import 'package:fc_core/fc_core.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import '../shared/send_trouble.dart';

/// The production Web API.
const slackApiUrl = 'https://slack.com/api';

/// Where the owner creates and changes the app.
const slackAppsUrl = 'https://api.slack.com/apps';

/// Error codes that no retry will change until the owner does something.
const _ownerErrors = {
  'access_denied',
  'account_inactive',
  'ekm_access_denied',
  'enterprise_is_restricted',
  'forbidden_team',
  'invalid_auth',
  'missing_scope',
  'no_permission',
  'not_allowed_token_type',
  'not_authed',
  'org_login_required',
  'team_access_not_granted',
  'token_expired',
  'token_revoked',
  'two_factor_setup_required',
};

/// Slack answered `ok: false`, or did not answer with JSON at all.
final class SlackError implements Exception {
  const SlackError(this.code, {this.status = 200, this.retryAfter});

  /// The documented error code, such as `channel_not_found`.
  final String code;
  final int status;
  final Duration? retryAfter;

  bool get needsOwner => _ownerErrors.contains(code);

  bool get isRateLimited =>
      status == 429 || code == 'ratelimited' || code == 'rate_limited';

  /// Slack says that part of the operation may have happened before the error.
  bool get mayHaveArrived =>
      code == 'fatal_error' ||
      code == 'internal_error' ||
      // No answer of Slack, whatever the status says.
      (code.startsWith('http_') && (status >= 500 || status < 400));

  /// Why a message was not sent.
  SendTrouble get trouble => switch (code) {
    'missing_scope' || 'no_permission' => SendTrouble.permissionMissing,
    'not_in_channel' || 'channel_not_found' => SendTrouble.notInChat,
    _ when needsOwner => SendTrouble.signInRefused,
    _ when isRateLimited => SendTrouble.mustWait,
    _ when mayHaveArrived => SendTrouble.unconfirmed,
    _ => SendTrouble.refused,
  };

  /// For the log.
  String get message => switch (code) {
    'invalid_auth' ||
    'not_authed' ||
    'token_revoked' ||
    'token_expired' ||
    'account_inactive' ||
    'not_allowed_token_type' =>
      'Slack rejected a token ($code). Copy the tokens again from '
          '$slackAppsUrl and enter them in the Slack settings.',
    'missing_scope' || 'no_permission' =>
      'The Slack app lacks a permission ($code). Compare it with the manifest '
          'at $slackAppsUrl and install the app to the workspace again.',
    'not_in_channel' || 'channel_not_found' =>
      'The bot is not in this Slack channel ($code). Invite it there with '
          '/invite.',
    _ => 'Slack answered $code',
  };

  /// What a failure to connect or to verify means for the channel.
  ChannelProblem toProblem() => needsOwner
      ? ChannelProblem.needsOwner(message, fault: _fault)
      : ChannelProblem.passing(
          message,
          fault: isRateLimited ? ChannelFault.rateLimited : ChannelFault.other,
          retryAfter: retryAfter,
        );

  ChannelFault get _fault => switch (code) {
    'invalid_auth' ||
    'not_authed' ||
    'token_revoked' ||
    'token_expired' ||
    'account_inactive' ||
    'not_allowed_token_type' => ChannelFault.tokenRejected,
    'missing_scope' || 'no_permission' => ChannelFault.scopesMissing,
    _ => ChannelFault.refused,
  };

  @override
  String toString() => 'SlackError: $code';
}

/// The Web API. Every answer is checked for `ok`.
final class SlackApi {
  SlackApi(this._setup, {required String baseUrl}) : _base = baseUrl;

  /// Longest wait for a rate limit before giving the caller the decision.
  static const patience = Duration(seconds: 10);

  final ChannelSetup _setup;
  final String _base;

  /// Method, and channel where the limit is per channel, to when it is free.
  final Map<String, Duration> _blocked = {};

  String get botToken => _setup.field('bot_token');
  String get appToken => _setup.field('app_token');

  /// Calls [method] with form encoding, which every method accepts. Lists and
  /// maps are sent as JSON and null arguments are left out.
  ///
  /// Throws [SlackError], [ServiceUnreachable] or [CancelledException]. A rate
  /// limit is waited out up to [maxWait], because Slack did nothing then.
  Future<ServiceReply> call(
    String method, {
    Map<String, Object?> arguments = const {},
    bool withAppToken = false,
    Duration maxWait = patience,
    required CancelToken cancel,
  }) async {
    final form = {
      for (final MapEntry(:key, :value) in arguments.entries)
        if (value != null) key: value is String ? value : jsonEncode(value),
    };
    final channel = form['channel'] ?? form['channel_id'];
    final key = channel == null ? method : '$method $channel';
    for (var attempt = 0; ; attempt++) {
      final wait = (_blocked[key] ?? Duration.zero) - _setup.clock.elapsed();
      if (wait > maxWait) {
        throw SlackError('ratelimited', status: 429, retryAfter: wait);
      }
      if (wait > Duration.zero) await cancel.delay(wait);
      final reply = await _setup.http.send(
        'POST',
        Uri.parse('$_base/$method'),
        headers: {
          'authorization': 'Bearer ${withAppToken ? appToken : botToken}',
        },
        form: form,
        cancel: cancel,
      );
      final body = reply.json;
      if (body.flag('ok')) return reply;
      final error = SlackError(
        body.str('error') ?? 'http_${reply.status}',
        status: reply.status,
        retryAfter: _retryAfter(reply),
      );
      if (!error.isRateLimited) throw error;
      final asked = error.retryAfter ?? const Duration(seconds: 1);
      _blocked[key] = _setup.clock.elapsed() + asked;
      if (asked > maxWait || attempt >= 2) {
        throw SlackError(error.code, status: reply.status, retryAfter: asked);
      }
    }
  }

  static Duration? _retryAfter(ServiceReply reply) {
    final seconds = double.tryParse(reply.headers['retry-after'] ?? '');
    return seconds == null || !seconds.isFinite || seconds < 0
        ? null
        : Duration(milliseconds: (seconds * 1000).ceil());
  }
}
