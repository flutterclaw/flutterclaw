import '../../api/cron.dart';
import '../../api/energy.dart';
import '../../kernel/kernel.dart';

/// Why [job], which is due, may not start now. Null when it may.
CronHold? holdOf(Kernel kernel, CronJob job) {
  final energy = kernel.energy.state;
  if (!energy.limits.runsUnattended) {
    return energy.reason == EnergyReason.overheated
        ? CronHold.overheated
        : CronHold.emptyBattery;
  }
  if (kernel.host.status.isOnline || _runsWithoutNetwork(kernel, job)) {
    return null;
  }
  // Looking at a file needs no model until something has changed.
  final onlyLooks =
      job.schedule is RunWhen &&
      kernel.store.cronEvents.waitingCount(job.id) == 0;
  return onlyLooks ? null : CronHold.offline;
}

bool _runsWithoutNetwork(Kernel kernel, CronJob job) {
  final agent = kernel.agents.find(job.agentId);
  final model =
      job.model ?? (agent == null ? null : kernel.models.modelOf(agent));
  // Without a model the run fails at once, and says so.
  if (model == null) return true;
  return kernel.models.providers.any(
    (provider) => provider.id == model.provider && provider.isLocal,
  );
}
