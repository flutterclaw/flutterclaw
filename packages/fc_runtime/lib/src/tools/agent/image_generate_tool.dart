import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../../attachments/attachment_shelf.dart';
import '../../engine/accounting.dart';
import '../../engine/local_time.dart';
import '../../engine/user_files.dart';
import '../../kernel/kernel.dart';
import '../../services/media/media_models.dart';
import '../files/content_type.dart';
import '../net/safe_http.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';
import 'image_source.dart';

/// `image_generate`: has pictures made, from words or from other pictures. The
/// engine hands what it returns to the user.
final class ImageGenerateTool extends Tool
    implements ExplainsAbsence, OpensAddresses {
  ImageGenerateTool(this._kernel, this._http);

  static const int _maxCount = 4;
  static const int _maxSources = 4;

  /// Pictures cost far more than words, and nobody watches a loop.
  static const int _maxInTurn = 8;
  static const int _maxPrompt = 8000;

  final Kernel _kernel;
  final SafeHttp _http;

  /// How many pictures the latest turns asked for.
  final Map<String, int> _asked = {};

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'image_generate',
    description:
        'Make pictures from a description, or change and combine pictures '
        'that exist. The user gets to see them, so do not send them again. '
        'Every picture costs money: make one, unless the user wants several.',
    parameters: schema(
      {
        'prompt': text(
          'What the picture shows and in which style, in detail. When it is '
          'made from another picture, what is to change.',
        ),
        'aspect_ratio': oneOf(
          const ['landscape', 'square', 'portrait'],
          'The shape. Leave it out to keep the shape of the picture you '
          'change; a new picture is then landscape.',
        ),
        'image_url': text(
          'A picture to change: a file in the workspace or an https:// '
          'address.',
        ),
        'reference_image_urls': list(
          text(),
          'More pictures to be guided by, such as a style or a face.',
          max: _maxSources - 1,
        ),
        'n': integer(
          'How many different pictures.',
          min: 1,
          max: _maxCount,
          fallback: 1,
        ),
        'quality': oneOf(
          const ['low', 'medium', 'high'],
          'How carefully it is made. High takes longer and costs more. Not '
          'every model knows it. Default: what the model finds best.',
        ),
        'model': text(
          'Another model for pictures, when the user wants one. A result names '
          'those there are.',
        ),
      },
      required: ['prompt'],
    ),
    toolset: 'media',
    risk: ToolRisk.write,
    isParallelSafe: true,
    timeout: const Duration(minutes: 10),
  );

  @override
  bool isAvailable(Principal principal) => absenceReason == null;

  @override
  String? get absenceReason {
    if (missingPainter(_kernel) case final company?) {
      return _kernel.say(
        '{company} is chosen for making pictures and is not connected.',
        {'company': company},
      );
    }
    if (mediaModelsFor(_kernel, MediaTask.makeImages).isNotEmpty) return null;
    // Not all of them are offered in every country.
    return _kernel.host.status.isInMainlandChina
        ? _kernel.say('Needs an account that makes pictures: OpenRouter.')
        : _kernel.say(
            'Needs an account that makes pictures: OpenAI, Google Gemini, '
            'OpenRouter or xAI.',
          );
  }

  @override
  List<WebRequest> requestsOf(JsonMap arguments) => imageRequests([
    arguments.str('image_url'),
    ...arguments.strings('reference_image_urls'),
  ]);

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('prompt') ?? '',
        explanation: _explain(arguments.text('model')?.trim(), say),
      );

  /// Says who gets the description and the pictures for it. When the first one
  /// cannot, the next does. A bare name can belong to several, and which one is
  /// taken depends on the agent.
  String _explain(String? model, Phrases say) {
    final models = model == null || model.isEmpty
        ? mediaModelsFor(_kernel, MediaTask.makeImages)
        : pictureModels(_kernel).where((it) => _isCalled(it, model));
    final ids = {for (final it in models) it.ref.provider};
    final names = [
      for (final id in ids)
        _kernel.models.providers
                .where((view) => view.id == id)
                .firstOrNull
                ?.name ??
            id,
    ];
    return switch (names) {
      [] => say('Makes a picture.'),
      [final name] => say(
        'Makes a picture. The description and the pictures for it go to {name}.',
        {'name': name},
      ),
      _ => say(
        'Makes a picture. The description and the pictures for it go to one of '
        'these, and to the next if it cannot do it: {names}.',
        {'names': names.join(', ')},
      ),
    };
  }

  static bool _isCalled(MediaModel model, String name) =>
      '${model.ref}' == name || model.ref.model == name;

  /// The model the agent of [context] thinks with.
  ModelRef? _ownOf(ToolContext context) =>
      switch (_kernel.agents.find(context.agentId)) {
        final agent? => _kernel.models.modelOf(agent),
        null => _kernel.models.defaultModel,
      };

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final prompt = arguments.requireStr('prompt').trim();
    if (prompt.isEmpty) throw const ToolFailure('The prompt is empty.');
    if (prompt.length > _maxPrompt) {
      throw const ToolFailure(
        'The prompt is longer than $_maxPrompt characters.',
      );
    }
    final count = (arguments.integer('n') ?? 1).clamp(1, _maxCount);
    final addresses = [
      ?arguments.text('image_url'),
      ...arguments.strings('reference_image_urls'),
    ];
    if (addresses.length > _maxSources) {
      throw const ToolFailure('At most $_maxSources pictures can be given.');
    }
    final own = _ownOf(context);
    final all = mediaModelsFor(_kernel, MediaTask.makeImages, own: own);
    if (all.isEmpty) throw ToolFailure(absenceReason ?? 'Not available.');
    final models = switch (arguments.text('model')?.trim()) {
      null || '' => all,
      final name => [_chosen(name, own)],
    };
    _count(context.turnId ?? context.agentId, count);
    final sources = [
      for (final address in addresses)
        await loadImage(_kernel, _http, address, context),
    ];
    return _make(
      models,
      // When the only one is gone, its account still has others. One that the
      // agent was asked to use has nobody in its place.
      reserve: identical(models, all) && all.length == 1
          ? [
              for (final other in pictureModels(_kernel, own: own))
                if (other.ref != all.single.ref &&
                    other.ref.provider == all.single.ref.provider)
                  other,
            ]
          : const [],
      count: count,
      prompt: prompt,
      shape: switch (arguments.str('aspect_ratio')) {
        'square' => ImageShape.square,
        'portrait' => ImageShape.tall,
        'landscape' => ImageShape.wide,
        // Another shape cuts a part of the picture off, or invents more of it.
        _ => sources.isEmpty ? ImageShape.wide : null,
      },
      quality: ImageQuality.values.asNameMap()[arguments.str('quality')],
      sources: sources,
      context: context,
    );
  }

  /// The model somebody has asked for, and no other in its place.
  MediaModel _chosen(String name, ModelRef? own) {
    final models = pictureModels(_kernel, own: own);
    return models.where((it) => _isCalled(it, name)).firstOrNull ??
        (throw ToolFailure(
          'There is no model "${oneLine(name, 100)}" for pictures. There are: '
          '${models.map((it) => it.ref).join(', ')}.',
        ));
  }

  void _count(String turnId, int count) {
    final before = _asked.remove(turnId) ?? 0;
    if (before + count > _maxInTurn) {
      _asked[turnId] = before;
      throw ToolFailure(
        'At most $_maxInTurn pictures can be made for one message, and '
        '$before were already asked for. Show the user what there is and ask '
        'whether to go on.',
      );
    }
    if (_asked.length >= 50) _asked.remove(_asked.keys.first);
    _asked[turnId] = before + count;
  }

  Future<ToolResult> _make(
    List<MediaModel> models, {
    required List<MediaModel> reserve,
    required int count,
    required String prompt,
    required ImageShape? shape,
    required ImageQuality? quality,
    required List<MediaPart> sources,
    required ToolContext context,
  }) async {
    LlmException? first;
    MediaModel? gone;
    for (final model in models.followedBy(reserve)) {
      if (gone == null && reserve.contains(model)) break;
      if (!sources.every(model.reads)) continue;
      try {
        final made = await _kernel.llm.makeImages(
          ImageRequest(
            model: model.ref,
            prompt: prompt,
            shape: shape,
            sources: sources,
            count: count,
            quality: quality,
            cancel: context.cancel,
          ),
        );
        _kernel.store.transaction(() => _book(model.ref, made, context));
        return await _result(
          await _bytesOf(made, model, context),
          prompt,
          model,
          context,
          insteadOf: reserve.contains(model) ? gone : null,
        );
      } on LlmException catch (error) {
        if (context.cancel.isCancelled) throw const CancelledException();
        first ??= error;
        if (error.failure == LlmFailure.modelNotFound ||
            error.failure == LlmFailure.modelEntitlement) {
          gone ??= model;
        }
        // Another account helps when this one is broken or empty, but what one
        // provider refuses to draw is not to be carried from door to door. A
        // picture that came too late may have been paid.
        if (!_isAboutAccount(error.failure)) break;
      }
    }
    if (first == null && models.every((model) => model.inputs.isEmpty)) {
      throw const ToolFailure(
        'The model for pictures makes them from words only. Describe the whole '
        'picture, without image_url.',
      );
    }
    throw first == null
        ? const ToolFailure(
            'These pictures are of a kind or size that cannot be used. PNG, '
            'JPEG and WebP work.',
          )
        : ToolFailure(
            first.failure == LlmFailure.contentPolicy
                ? 'The provider did not make the picture: ${first.message} '
                      'Tell the user, or change the description.'
                : 'No picture was made: ${first.message}',
            wasExecuted: true,
          );
  }

  void _book(ModelRef model, MadeImages made, ToolContext context) {
    if (context.sessionId case final sessionId?) {
      return bookUsage(
        _kernel,
        sessionId: sessionId,
        model: model,
        usage: made.usage,
        costUsd: made.costUsd,
      );
    }
    _kernel.store.usage.add(
      day: today(_kernel),
      agentId: context.agentId,
      model: model,
      source: 'client',
      usage: made.usage,
      costUsd: made.costUsd,
    );
  }

  static bool _isAboutAccount(LlmFailure failure) => switch (failure) {
    LlmFailure.auth ||
    LlmFailure.authPermanent ||
    LlmFailure.keyRestricted ||
    LlmFailure.billing ||
    LlmFailure.rateLimit ||
    LlmFailure.modelNotFound ||
    LlmFailure.modelEntitlement ||
    LlmFailure.notConfigured => true,
    _ => false,
  };

  /// The pictures of [made], also those that are still on a server.
  Future<List<List<int>>> _bytesOf(
    MadeImages made,
    MediaModel model,
    ToolContext context,
  ) async {
    final server = _kernel.models.providers
        .where((view) => view.id == model.ref.provider && view.isCustom)
        .firstOrNull;
    return [
      for (final image in made.images) image.bytes,
      for (final address in made.addresses)
        await fetchImage(
          _http,
          address,
          context,
          // The user's own server may be at home, and only that one.
          reach: server == null
              ? const PublicReach()
              : ConfiguredReach(server.baseUrl),
        ),
    ];
  }

  Future<ToolResult> _result(
    List<List<int>> images,
    String prompt,
    MediaModel model,
    ToolContext context, {
    required MediaModel? insteadOf,
  }) async {
    final shelf = AttachmentShelf(_kernel);
    final media = <MediaPart>[];
    for (final (index, bytes) in images.indexed) {
      final type = sniffImage(bytes);
      if (type == null) continue;
      final stored = await _kernel.media.import(
        Stream.value(bytes),
        name:
            '${_nameOf(prompt)}${images.length > 1 ? '-${index + 1}' : ''}'
            '.${type.split('/').last.replaceFirst('jpeg', 'jpg')}',
        mimeType: type,
      );
      final part = MediaPart(
        mimeType: type,
        blob: stored.blob,
        name: stored.name,
      );
      await shelf.place(
        part,
        workspace: context.workspace,
        cancel: context.cancel,
      );
      media.add(part);
    }
    if (media.isEmpty) {
      throw const ToolFailure(
        'The provider sent something that is not a picture.',
        wasExecuted: true,
      );
    }
    final others = [
      for (final other in pictureModels(_kernel))
        if (other.ref != model.ref) other.ref,
    ];
    return ToolResult(
      text: [
        if (insteadOf != null)
          '${insteadOf.ref.model} is not available any more. Tell the user that '
              '${model.name ?? model.ref.model} made this one, and that '
              'another can be chosen in the app under AI account.',
        'Made with ${model.ref.model}. '
            '${filesForProgram(_kernel, context) ?? 'The user gets to see:'}',
        for (final part in media) '- ${attachmentPlace(part)}',
        if (model.inputs.isNotEmpty)
          'To change one, give its path as image_url.',
        if (others.isNotEmpty) 'Other models: ${others.join(', ')}.',
      ].join('\n'),
      media: media,
      summary: oneLine(prompt, 80),
    );
  }

  /// The first words of [prompt].
  static String _nameOf(String prompt) {
    final words = RegExp(r'[\p{L}\p{N}]+', unicode: true)
        .allMatches(prompt.toLowerCase())
        .map((match) => match[0]!)
        .take(5)
        .join('-');
    return words.isEmpty ? 'picture' : safeHead(words, 40);
  }
}
