import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_names.dart';

/// What the service offers, in its own words.
class ServiceTools extends StatelessWidget {
  const ServiceTools({required this.service, required this.tools, super.key});

  final McpServer service;
  final List<ToolDescriptor> tools;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    if (tools.isEmpty) return const SliverToBoxAdapter();
    return FcSliverSection(
      header: words.servicesTools,
      footer: words.servicesToolsText,
      itemCount: tools.length,
      itemBuilder: (context, index) {
        final descriptor = tools[index];
        return FcRow(
          title: serviceToolTitle(descriptor.name, service.name),
          subtitle: descriptor.description.isEmpty
              ? null
              : words.revealed(descriptor.description),
          maxSubtitleLines: 3,
        );
      },
    );
  }
}
