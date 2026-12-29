import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/attempt.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_form.dart';
import 'service_words.dart';

/// What can be done with a service from its row. Removing is the last one.
List<FcAction> serviceActions(
  BuildContext context,
  WidgetRef ref,
  McpServer service,
) {
  final words = context.words;
  final services = ref.read(thisPhoneProvider).services;
  String say(Trouble trouble) => words.serviceTrouble(trouble);
  return [
    FcAction(
      label: service.isEnabled ? words.servicesTurnOff : words.servicesTurnOn,
      icon: service.isEnabled ? FcIcon.pause : FcIcon.play,
      onSelected: () => unawaited(
        attempt(
          context,
          // As it is now: the menu may have been open for a while.
          () => services.save(
            serviceNow(
              services,
              service,
            ).copyWith(isEnabled: !service.isEnabled),
          ),
          say: say,
        ),
      ),
    ),
    if (service.isEnabled && !waitsForUser(service))
      FcAction(
        label: words.servicesReconnect,
        icon: FcIcon.retry,
        onSelected: () => unawaited(
          attempt(context, () => services.reconnect(service.name), say: say),
        ),
      ),
    FcAction(
      label: words.servicesEdit,
      icon: FcIcon.edit,
      onSelected: () =>
          unawaited(editService(context, serviceNow(services, service))),
    ),
    FcAction(
      label: words.appRemove,
      icon: FcIcon.delete,
      destructive: true,
      section: 1,
      onSelected: () => unawaited(removeService(context, services, service)),
    ),
  ];
}

/// Whether it is a program that cannot start before the user has done something.
bool waitsForUser(McpServer service) => const {
  McpConnectionState.needsConsent,
  McpConnectionState.needsLinux,
}.contains(service.state);

/// [service] as it is stored now.
McpServer serviceNow(Services services, McpServer service) =>
    services.all.value.where((now) => now.name == service.name).firstOrNull ??
    service;

/// Asks, then removes. Completes with whether it is gone.
Future<bool> removeService(
  BuildContext context,
  Services services,
  McpServer service,
) async {
  final words = context.words;
  final title = words.serviceName(service);
  final sure = await showFcConfirm(
    context,
    title: words.servicesRemoveTitle(title),
    message: service.hasCredential || service.headers.isNotEmpty
        ? words.servicesRemoveKeyText
        : words.servicesRemoveText,
    confirm: words.appRemove,
    destructive: true,
  );
  if (!sure || !context.mounted) return false;
  return attempt(context, () => services.remove(service.name));
}
