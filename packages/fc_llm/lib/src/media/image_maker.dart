import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:http/http.dart' as http;

import '../catalog/listed_media.dart';
import '../http/llm_http.dart';
import '../model/error.dart';
import '../model/media_work.dart';
import '../model/usage.dart';
import '../provider/profile.dart';
import '../provider/provider.dart';
import '../transport/openai_chat.dart';
import 'media_catalog.dart';
import 'media_costs.dart';
import 'media_runner.dart';

/// Has pictures made.
final class ImageMaker {
  const ImageMaker(this._runner);

  final MediaRunner _runner;

  Future<MadeImages> run(
    ProviderConfig provider,
    MediaModel model,
    MediaRoute route,
    ImageRequest request,
  ) async {
    final sources = [
      for (final source in request.sources) await dataAddressOf(source),
    ];
    // These make one picture for each request, or do not say whether they can
    // make more.
    final isSingle =
        route == MediaRoute.geminiImages ||
        route == MediaRoute.openRouterImages ||
        route == MediaRoute.openAiImages &&
            tailOf(model.ref.model) == 'dall-e-3';
    Future<JsonMap> send(WireRequest wire) =>
        _runner.send(provider, model.ref, wire, cancel: request.cancel);
    Future<JsonMap> ask() => switch (route) {
      MediaRoute.geminiImages => send(_gemini(provider, request, sources)),
      MediaRoute.openRouterImages => send(
        _openRouter(provider, request, sources),
      ),
      MediaRoute.xaiImages => send(_xai(provider, request, sources)),
      _ => _askServer(provider, request, sources, send),
    };
    final answers = await Future.wait([
      for (var i = 0; i < (isSingle ? request.count : 1); i++) ask(),
    ]);
    final images = <MadeImage>[];
    final addresses = <Uri>[];
    var usage = LlmUsage.zero;
    double? cost;
    for (final json in answers) {
      final made = route == MediaRoute.geminiImages
          ? _geminiImages(json)
          : _listed(json);
      images.addAll(made);
      final elsewhere = made.isEmpty ? _addressesIn(json) : const <Uri>[];
      addresses.addAll(elsewhere);
      final used = mediaUsage(json);
      usage += used;
      final price = imageCost(
        model,
        json,
        used,
        made.length + elsewhere.length,
      );
      if (price != null) cost = (cost ?? 0) + price;
    }
    if (images.isEmpty && addresses.isEmpty) throw _refusal(answers.first);
    return MadeImages(
      images,
      addresses: addresses,
      usage: usage,
      costUsd: cost,
    );
  }

  /// Some servers do not know `response_format`, or not this one, and send an
  /// address without it. Nobody can tell from the name of a model, and what they
  /// say about it differs. Nothing was made by then, so a second try is free.
  static Future<JsonMap> _askServer(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
    Future<JsonMap> Function(WireRequest wire) send,
  ) async {
    final fields = <String, Object?>{
      'model': request.model.model,
      'prompt': request.prompt,
      ..._habitsOf(provider, request),
    };
    try {
      return await send(await _openAi(provider, request, sources, fields));
    } on LlmException catch (error) {
      if (error.failure != LlmFailure.formatError ||
          !const {400, 422}.contains(error.status) ||
          fields.remove('response_format') == null) {
        rethrow;
      }
      return send(await _openAi(provider, request, sources, fields));
    }
  }

  static Future<WireRequest> _openAi(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
    JsonMap fields,
  ) async {
    if (sources.isEmpty) {
      return WireRequest.postJson(
        apiUri(provider.baseUrl, const ['images', 'generations']),
        fields,
      );
    }
    final uri = apiUri(provider.baseUrl, const ['images', 'edits']);
    if (profileOf(provider).id == 'openai') {
      return WireRequest.postJson(uri, {
        ...fields,
        'images': [
          for (final source in sources) {'image_url': source},
        ],
      });
    }
    // Only OpenAI itself reads JSON here.
    final form = http.MultipartRequest('POST', uri)
      ..fields.addAll({
        for (final MapEntry(:key, :value) in fields.entries) key: '$value',
      });
    for (final (index, source) in request.sources.indexed) {
      final bytes = await bytesOf(source);
      form.files.add(
        http.MultipartFile.fromBytes(
          sources.length == 1 ? 'image' : 'image[]',
          bytes,
          filename: 'picture-${index + 1}.${source.mimeType.split('/').last}',
          // Without its type a picture is refused by some.
          contentType: http.MultipartFile.fromBytes(
            '',
            const [],
          ).contentType.change(mimeType: source.mimeType),
        ),
      );
    }
    final body = await form.finalize().toBytes();
    return WireRequest('POST', uri, headers: form.headers, body: body);
  }

  /// What each family of models takes, wherever it runs. A word that one does not
  /// know makes most servers refuse the request. Without a shape there is no
  /// size either: a changed picture then keeps its own. What a photo of a phone
  /// says about its width and height is no help, because it is often stored
  /// lying.
  static JsonMap _habitsOf(ProviderConfig provider, ImageRequest request) {
    final name = tailOf(request.model.model);
    String? size(String tall, String wide) => switch (request.shape) {
      null => null,
      ImageShape.square => '1024x1024',
      ImageShape.tall => tall,
      ImageShape.wide => wide,
    };
    return switch (name) {
      'dall-e-3' => {
        'n': 1,
        'size': ?size('1024x1792', '1792x1024'),
        if (request.quality case final quality?)
          'quality': quality == ImageQuality.high ? 'hd' : 'standard',
        'response_format': 'b64_json',
      },
      // Only squares.
      'dall-e-2' => {
        'n': request.count,
        'size': '1024x1024',
        'response_format': 'b64_json',
      },
      // They refuse `response_format` and send the picture itself anyway.
      _ when name.contains('gpt-image') || profileOf(provider).id == 'openai' =>
        {
          'n': request.count,
          'size': ?size('1024x1536', '1536x1024'),
          'quality': ?request.quality?.name,
        },
      _ => {
        'n': request.count,
        'size': ?size('1024x1536', '1536x1024'),
        'response_format': 'b64_json',
      },
    };
  }

  static WireRequest _xai(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
  ) {
    final images = [
      for (final source in sources) {'type': 'image_url', 'url': source},
    ];
    return WireRequest.postJson(
      apiUri(provider.baseUrl, [
        'images',
        if (sources.isEmpty) 'generations' else 'edits',
      ]),
      {
        'model': request.model.model,
        'prompt': request.prompt,
        'n': request.count,
        'response_format': 'b64_json',
        // One picture keeps its own shape.
        if (images.length != 1)
          'aspect_ratio': _ratioOf(request.shape ?? ImageShape.wide),
        if (images.length == 1) 'image': images.single,
        if (images.length > 1) 'images': images,
      },
    );
  }

  static WireRequest _openRouter(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
  ) => WireRequest.postJson(apiUri(provider.baseUrl, const ['images']), {
    'model': request.model.model,
    'prompt': request.prompt,
    'aspect_ratio': ?_ratioOf(request.shape),
    'quality': ?request.quality?.name,
    if (sources.isNotEmpty)
      'input_references': [
        for (final source in sources)
          {
            'type': 'image_url',
            'image_url': {'url': source},
          },
      ],
  });

  static WireRequest _gemini(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
  ) => WireRequest.postJson(
    apiUri(provider.baseUrl, [
      'models',
      '${request.model.model}:generateContent',
    ]),
    {
      'contents': [
        {
          'role': 'user',
          'parts': [
            for (final source in sources)
              {
                'inlineData': {
                  'mimeType': source.substring(5, source.indexOf(';')),
                  'data': source.substring(source.indexOf(',') + 1),
                },
              },
            {'text': request.prompt},
          ],
        },
      ],
      'generationConfig': {
        'responseModalities': ['IMAGE'],
        if (_ratioOf(request.shape) case final ratio?)
          'imageConfig': {'aspectRatio': ratio},
      },
    },
  );

  static String? _ratioOf(ImageShape? shape) => switch (shape) {
    null => null,
    ImageShape.square => '1:1',
    ImageShape.tall => '9:16',
    ImageShape.wide => '16:9',
  };

  static List<MadeImage> _listed(JsonMap json) => [
    for (final item in json.objects('data'))
      ?_image(
        item.text('b64_json') ?? _dataIn(item.str('url')),
        item.str('media_type') ?? item.str('mime_type'),
      ),
  ];

  /// The picture itself in a `data:` address, which some servers send.
  static String? _dataIn(String? url) =>
      url != null && url.startsWith('data:image/') && url.contains(';base64,')
      ? url.substring(url.indexOf(',') + 1)
      : null;

  static List<Uri> _addressesIn(JsonMap json) => [
    for (final item in json.objects('data'))
      if (Uri.tryParse(item.str('url') ?? '') case final address?
          when address.isScheme('https') || address.isScheme('http'))
        address,
  ];

  static List<MadeImage> _geminiImages(JsonMap json) => [
    for (final candidate in json.objects('candidates'))
      for (final part
          in candidate.object('content')?.objects('parts') ?? const <JsonMap>[])
        // Sketches the model made while it was thinking.
        if (part.boolean('thought') != true)
          ?_image(
            part.object('inlineData')?.str('data'),
            part.object('inlineData')?.str('mimeType'),
          ),
  ];

  static MadeImage? _image(String? data, String? mimeType) {
    if (data == null || data.isEmpty) return null;
    final Uint8List bytes;
    try {
      bytes = base64Decode(base64.normalize(data));
    } on FormatException {
      return null;
    }
    return MadeImage(bytes, mimeType ?? 'image/png');
  }

  /// Gemini answers a request it does not like with success and no picture.
  static LlmException _refusal(JsonMap json) {
    final candidate = json.objects('candidates').firstOrNull;
    final reason =
        json.object('promptFeedback')?.str('blockReason') ??
        candidate?.str('finishReason');
    final words = [
      for (final part
          in candidate?.object('content')?.objects('parts') ??
              const <JsonMap>[])
        ?part.str('text'),
    ].join(' ').trim();
    final isRefused = reason != null && reason != 'STOP';
    return LlmException(
      isRefused || words.isNotEmpty
          ? LlmFailure.contentPolicy
          : LlmFailure.incompleteResponse,
      words.isNotEmpty
          ? oneLineOf(words)
          : isRefused
          ? 'The provider did not make the picture ($reason).'
          : 'The provider sent no picture.',
    );
  }

  static String oneLineOf(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ');
    return line.length > 300 ? '${line.substring(0, 300)}…' : line;
  }
}
