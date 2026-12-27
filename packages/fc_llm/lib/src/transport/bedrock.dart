import 'package:fc_core/fc_core.dart';

import '../error/provider_error.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/event.dart';
import '../wire/aws_event_stream.dart';
import 'bedrock_decoder.dart';
import 'bedrock_encoder.dart';
import 'openai_chat.dart';
import 'route_call.dart';
import 'transport.dart';

/// Amazon Bedrock's `ConverseStream`.
final class BedrockTransport implements LlmTransport {
  const BedrockTransport();

  static const String formatName = 'bedrock_converse';

  @override
  String get format => formatName;

  @override
  Future<WireRequest> encode(RouteCall call) async => WireRequest.postJson(
    apiUri(call.provider.baseUrl, ['model', call.modelId, 'converse-stream']),
    await BedrockEncoder(call).body(),
    headers: const {'accept': 'application/vnd.amazon.eventstream'},
  );

  /// Failures after the start arrive as frames of their own kind. They are
  /// renamed so that the decoder sees them as errors.
  @override
  Stream<WireEvent> events(WireResponse response) async* {
    try {
      await for (final frame in decodeAwsFrames(response.body)) {
        yield (
          name: frame.messageType == 'event'
              ? frame.type
              : '$bedrockErrorPrefix${frame.type}',
          data: frame.text,
        );
      }
    } on FormatException catch (error) {
      throw LlmException(LlmFailure.network, error.message);
    }
  }

  @override
  StreamDecoder decoder(RouteCall call, void Function(LlmEvent) emit) =>
      BedrockDecoder(call, emit);
}

const String bedrockErrorPrefix = 'error:';

/// The region a Bedrock host belongs to.
String bedrockRegion(RouteCall call) =>
    call.provider.region ??
    RegExp(r'^bedrock-runtime(?:-fips)?\.([a-z0-9-]+)\.')
        .firstMatch(call.provider.baseUrl.host)?[1] ??
    'us-east-1';

/// Reads an exception frame.
ProviderError bedrockError(String type, JsonMap json) => ProviderError(
  message: '${json['message'] ?? json['Message'] ?? type}',
  code: type,
  body: json,
);
