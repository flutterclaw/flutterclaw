import '../wire/method_table.dart';
import 'config.dart';
import 'config_set.dart';
import 'cron.dart';
import 'inbox.dart';
import 'misc.dart';
import 'misc_commands.dart';
import 'models.dart';
import 'profiles.dart';
import 'profiles_edit.dart';
import 'setup.dart';
import 'skills.dart';
import 'tools.dart';
import 'tools_mcp.dart';

/// Registers the methods that are about neither one session nor a prompt.
///
/// What is not registered here or by the session side is answered with
/// "method not found", which is how clients learn that a feature is absent.
void addCatalogMethods(MethodTable table) {
  addConfigMethods(table);
  addConfigSetMethod(table);
  addModelMethods(table);
  addSetupMethods(table);
  addCommandListMethods(table);
  addProfileMethods(table);
  addProfileEditMethods(table);
  addCronMethods(table);
  addInboxMethods(table);
  addSkillMethods(table);
  addToolMethods(table);
  addMcpMethods(table);
  addMiscMethods(table);
}
