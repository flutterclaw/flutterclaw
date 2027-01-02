/// Provider-neutral access to language models.
///
/// The runtime describes *what* to generate with an [LlmRequest]; this package
/// decides *how*: which wire format, which credential, when to retry and when
/// to fall back. A request yields a stream of [LlmEvent]s that ends with
/// exactly one [LlmCompleted] or with one [LlmException].
library;

export 'src/auth/loopback_listener.dart';
export 'src/auth/pkce.dart';
export 'src/catalog/free_models.dart';
export 'src/catalog/generations.dart';
export 'src/catalog/makers.dart';
export 'src/catalog/price_level.dart';
export 'src/catalog/recommended.dart';
export 'src/model/client.dart';
export 'src/model/content.dart';
export 'src/model/error.dart';
export 'src/model/event.dart';
export 'src/model/live.dart';
export 'src/model/media_work.dart';
export 'src/model/model_info.dart';
export 'src/model/request.dart';
export 'src/model/usage.dart';
export 'src/phone/phone_model.dart';
export 'src/provider/backend.dart';
export 'src/provider/known_providers.dart';
export 'src/provider/provider.dart';
export 'src/router/llm_router.dart';
export 'src/transport/effort.dart';
export 'src/transport/repetition.dart' show isRunaway, textBeforeLoop;
export 'src/transport/thoughts.dart' show thoughtsIn;
