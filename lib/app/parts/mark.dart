import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// The sign of a company or a messenger on a small tile, or its first letter.
/// Stands next to its name.
class Mark extends StatelessWidget {
  /// For a provider of models.
  Mark.provider(String id, {required this.name, this.size = 40, super.key})
    : _asset = switch (id) {
        'anthropic' || 'bedrock' || 'deepseek' || 'openrouter' => //
        'assets/providers/$id.svg',
        'gemini' || 'google' => 'assets/providers/google.svg',
        'xai' => 'assets/providers/xai.svg',
        'openai' || 'chatgpt' => 'assets/providers/openai.svg',
        'ollama' || 'ollama-cloud' => 'assets/providers/ollama.svg',
        _ => null,
      };

  Mark.channel(String id, {required this.name, this.size = 40, super.key})
    : _asset = switch (id) {
        'discord' ||
        'signal' ||
        'slack' ||
        'telegram' ||
        'whatsapp' => 'assets/channels/$id.svg',
        _ => null,
      };

  /// For everything without a sign that people know.
  const Mark.letter({required this.name, this.size = 40, super.key})
    : _asset = null;

  final String name;
  final double size;
  final String? _asset;

  @override
  Widget build(BuildContext context) {
    final color = context.colors.text;
    final asset = _asset;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: context.colors.fill,
            shape: RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(size * 0.28),
            ),
          ),
          child: Center(
            child: asset == null
                ? Text(
                    name.characters.firstOrNull?.toUpperCase() ?? '?',
                    textScaler: TextScaler.noScaling,
                    style: context.type.headline.copyWith(
                      color: color,
                      fontSize: size * 0.45,
                      height: 1,
                    ),
                  )
                : SvgPicture.asset(
                    asset,
                    width: size * 0.55,
                    height: size * 0.55,
                    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
                  ),
          ),
        ),
      ),
    );
  }
}
