import 'dart:convert';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';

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
        route == MediaRoute.openRouterImages;
    final wire = switch (route) {
      MediaRoute.geminiImages => _gemini(provider, request, sources),
      MediaRoute.openRouterImages => _openRouter(provider, request, sources),
      MediaRoute.xaiImages => _xai(provider, request, sources),
      _ => _openAi(provider, request, sources),
    };
    final answers = await Future.wait([
      for (var i = 0; i < (isSingle ? request.count : 1); i++)
        _runner.send(provider, model.ref, wire, cancel: request.cancel),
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

  static WireRequest _openAi(
    ProviderConfig provider,
    ImageRequest request,
    List<String> sources,
  ) => WireRequest.postJson(
    apiUri(provider.baseUrl, [
      'images',
      if (sources.isEmpty) 'generations' else 'edits',
    ]),
    {
      'model': request.model.model,
      'prompt': request.prompt,
      'n': request.count,
      'size': switch (request.shape) {
        ImageShape.square => '1024x1024',
        ImageShape.tall => '1024x1536',
        ImageShape.wide => '1536x1024',
      },
      'quality': ?request.quality?.name,
      // OpenAI refuses the word, and sends pictures anyway. Others send only
      // an address without it.
      if (profileOf(provider).id != 'openai') 'response_format': 'b64_json',
      if (sources.isNotEmpty)
        'images': [
          for (final source in sources) {'image_url': source},
        ],
    },
  );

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
        if (images.length != 1) 'aspect_ratio': _ratioOf(request.shape),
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
    'aspect_ratio': _ratioOf(request.shape),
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
        'imageConfig': {'aspectRatio': _ratioOf(request.shape)},
      },
    },
  );

  static String _ratioOf(ImageShape shape) => switch (shape) {
    ImageShape.square => '1:1',
    ImageShape.tall => '9:16',
    ImageShape.wide => '16:9',
  };

  static List<MadeImage> _listed(JsonMap json) => [
    for (final item in json.objects('data'))
      ?_image(
        item.str('b64_json'),
        item.str('media_type') ?? item.str('mime_type'),
      ),
  ];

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
