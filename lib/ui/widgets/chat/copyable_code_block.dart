import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutterclaw/l10n/l10n_extension.dart';

/// Fenced code block with a copy button; used as GptMarkdown.codeBuilder.
class CopyableCodeBlock extends StatelessWidget {
  const CopyableCodeBlock({super.key, required this.code});
  final String code;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Stack(
      alignment: Alignment.topRight,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 12, 40, 12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(
            code,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 13.5,
              color: theme.colorScheme.onSurface,
              height: 1.4,
            ),
          ),
        ),
        IconButton(
          iconSize: 16,
          padding: const EdgeInsets.all(8),
          constraints: const BoxConstraints(),
          icon: Icon(Icons.copy, size: 16, color: theme.colorScheme.onSurfaceVariant),
          tooltip: context.l10n.copyTooltip,
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(context.l10n.copiedToClipboard),
                duration: const Duration(seconds: 1),
              ),
            );
          },
        ),
      ],
    );
  }
}
