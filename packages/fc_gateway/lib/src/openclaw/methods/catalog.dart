/// Status, lists and settings: what clients read about the gateway and change
/// in it, besides conversations.
library;

import 'package:fc_core/fc_core.dart';

import '../wire/hub.dart';
import 'catalog_agents.dart';
import 'catalog_channels.dart';
import 'catalog_config.dart';
import 'catalog_cron.dart';
import 'catalog_events.dart';
import 'catalog_health.dart';
import 'catalog_models.dart';
import 'catalog_prefs.dart';
import 'catalog_skills.dart';
import 'catalog_system.dart';
import 'catalog_tools.dart';
import 'catalog_usage.dart';
import 'catalog_voice.dart';
import 'method_table.dart';

/// Adds the methods of this part and starts to report changes.
void registerCatalog(MethodTable table, OpenClawHub hub) {
  registerSystem(table);
  registerAgents(table);
  registerModels(table);
  registerConfig(table);
  registerCron(table);
  registerTools(table);
  registerSkills(table);
  registerVoice(table);
  registerChannels(table);
  registerUsage(table);
  registerPrefs(table);
  final events = _events[hub] = CatalogEvents(hub);
  hub.nodes.closeWith(events.close);
}

/// Who reports the changes to the operators of each gateway.
final Expando<CatalogEvents> _events = Expando();

/// The health part of the greeting of an operator. From that greeting on the
/// operator hears of changes.
JsonMap healthSnapshot(OpenClawHub hub) {
  _events[hub]?.watch();
  return healthView(hub.context.runtime, now: hub.context.clock.now());
}
