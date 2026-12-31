import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../words/words.dart';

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
      },
      // The AI that the phone brings with it.
      _icon = switch (id) {
        'phone' => FcIcon.phone,
        // Those that the user has downloaded.
        'downloaded' => FcIcon.download,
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
      },
      _icon = null;

  /// For everything without a sign that people know.
  const Mark.letter({required this.name, this.size = 40, super.key})
    : _asset = null,
      _icon = null;

  /// For a row among others with a mark, so that all of them begin in line.
  const Mark.icon(FcIcon icon, {this.size = 40, super.key})
    : name = '',
      _asset = null,
      _icon = icon;

  final String name;
  final double size;
  final String? _asset;
  final FcIcon? _icon;

  /// How much of the tile the sign takes. The ring of Signal is so fine that it
  /// needs more to be seen.
  double get _share => _asset == 'assets/channels/signal.svg' ? 0.66 : 0.55;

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
            child: _icon != null
                ? FcIconView(_icon, size: size * _share, color: color)
                : asset == null
                ? Text(
                    context.words.begin(name.characters.firstOrNull ?? '?'),
                    textScaler: TextScaler.noScaling,
                    style: context.type.headline.copyWith(
                      color: color,
                      fontSize: size * 0.45,
                      height: 1,
                    ),
                  )
                : SvgPicture.asset(
                    asset,
                    width: size * _share,
                    height: size * _share,
                    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
                  ),
          ),
        ),
      ),
    );
  }
}
