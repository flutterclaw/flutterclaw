import 'dart:math';

import 'package:fc_core/fc_core.dart';

import '../auth/token_renewer.dart';
import '../catalog/model_registry.dart';
import '../provider/backend.dart';
import '../provider/provider.dart';
import 'attempt.dart';
import 'credential_pool.dart';
import 'retry_policy.dart';
import 'route_memory.dart';
import 'seams.dart';

/// Everything the requests of one router share.
final class RouterCore {
  RouterCore({
    required this.providers,
    required this.pool,
    required this.renewer,
    required this.runner,
    required this.registry,
    required this.environment,
    required this.clock,
    required this.seams,
    required this.random,
  });

  final ProviderDirectory providers;
  final CredentialPool pool;
  final TokenRenewer renewer;
  final AttemptRunner runner;
  final ModelRegistry registry;
  final LlmEnvironment environment;
  final Clock clock;
  final RouterSeams seams;
  final Random? random;
  final RouteMemory memory = RouteMemory();
  static const RetryPolicy policy = RetryPolicy();
}
