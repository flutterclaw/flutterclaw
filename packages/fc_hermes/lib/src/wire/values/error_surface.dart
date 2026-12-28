import 'package:fc_core/fc_core.dart';

import '../json_fields.dart';

/// Where a failed turn broke, with what a UI needs to offer the right fix.
final class HermesErrorSurface {
  const HermesErrorSurface({
    required this.layer,
    required this.code,
    required this.retryable,
    this.provider,
    this.providerLabel,
    this.model,
    this.authKind,
    this.resetsAt,
    this.billingUrl,
    this.limitMessage,
    this.isProviderMissing = false,
    this.raw = const {},
  });

  factory HermesErrorSurface.fromJson(JsonMap json) => HermesErrorSurface(
    layer: json.str('layer') ?? '',
    code: json.str('code') ?? '',
    retryable: json.flag('retryable'),
    provider: json.text('provider'),
    providerLabel: json.text('provider_label'),
    model: json.text('model'),
    authKind: json.text('auth_kind'),
    resetsAt: json.epoch('resets_at'),
    billingUrl: json.text('billing_url'),
    limitMessage: json.object('usage_limit')?.text('message'),
    isProviderMissing: json.flag('provider_missing'),
    raw: json,
  );

  /// `provider`, `gateway`, and so on.
  final String layer;
  final String code;
  final bool retryable;
  final String? provider;
  final String? providerLabel;
  final String? model;

  /// `api_key` or `oauth`: which kind of credential to renew.
  final String? authKind;
  final DateTime? resetsAt;
  final String? billingUrl;
  final String? limitMessage;

  /// No provider was ever set up. [code] is then the one of a refused key.
  final bool isProviderMissing;
  final JsonMap raw;
}
