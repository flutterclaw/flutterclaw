import 'package:fc_design/fc_design.dart';

import '../../app/parts/said.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'service_names.dart';

extension ServiceWords on Words {
  /// What people call [service].
  String serviceName(McpServer service) => switch (service.title) {
    final title? => revealed(title),
    null => serviceTitle(service.name),
  };

  /// One line about how a service is doing.
  String serviceState(McpServer service) => switch (service.state) {
    _ when !service.isEnabled => servicesOff,
    McpConnectionState.off => servicesNotYet,
    McpConnectionState.connecting => switch (service.step) {
      McpStep.installing => servicesInstalling,
      McpStep.starting => servicesStarting,
      null => servicesConnecting,
    },
    McpConnectionState.ready => servicesReady(service.toolCount),
    McpConnectionState.needsLogin => switch (service.signIn) {
      McpSignIn.ended => connectorSignInAgain,
      _
          when Connector.of(service)?.login == ConnectorLogin.key ||
              service.hasCredential =>
        servicesNeedsKey,
      _ => connectorNeedsSignIn,
    },
    McpConnectionState.needsConsent => servicesNeedsConsent,
    McpConnectionState.needsLinux => servicesNeedsLinux,
    McpConnectionState.failed =>
      service.program == null ? servicesFailed : servicesProgramFailed,
  };

  /// Why something with a service did not work. [secrets] are what was sent to
  /// it.
  String serviceTrouble(Trouble trouble, {List<String> secrets = const []}) {
    final text = switch (trouble.kind) {
      TroubleKind.unreachable ||
      TroubleKind.refused ||
      TroubleKind.unknownHost => servicesCantReach,
      TroubleKind.timeout => servicesTooSlow,
      TroubleKind.certificate => servicesNotSafe,
      TroubleKind.rejected => '$servicesRefused.',
      TroubleKind.notReady => servicesDown,
      TroubleKind.busy => servicesBusy,
      TroubleKind.notFound => servicesNotThere,
      TroubleKind.refusedByMachine ||
      TroubleKind.unsupported => servicesNotTaken,
      _ => this.trouble(trouble),
    };
    final details = switch (trouble.kind) {
      TroubleKind.rejected ||
      TroubleKind.refusedByMachine ||
      TroubleKind.unsupported => said(trouble.detail, secrets: secrets),
      _ => null,
    };
    return [text, if (details != null) servicesDetails(details)].join('\n');
  }
}

FcTone serviceTone(McpServer service) => switch (service.state) {
  _ when !service.isEnabled => FcTone.neutral,
  McpConnectionState.off || McpConnectionState.connecting => FcTone.neutral,
  McpConnectionState.needsConsent ||
  McpConnectionState.needsLinux => FcTone.needsYou,
  McpConnectionState.ready => FcTone.success,
  McpConnectionState.needsLogin || McpConnectionState.failed => FcTone.danger,
};
