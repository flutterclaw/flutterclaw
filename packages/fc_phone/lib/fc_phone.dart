/// What agents can do with this phone.
///
/// The app implements `Phone` with the functions of the system. The agents that
/// live here use it through tools; agents on other machines borrow it, as far as
/// the user allows.
library;

// `HealthRecords` is written in the words of Hermes.
export 'package:fc_hermes/fc_hermes.dart'
    show ContactField, HealthEntry, HealthMetric;

export 'src/consent/borrower.dart';
export 'src/consent/lending_gate.dart' show LendingGate;
export 'src/consent/lending_refused.dart';
export 'src/consent/lending_request.dart';
export 'src/consent/lending_rules.dart';
export 'src/consent/lending_store.dart';
export 'src/lending/phone_loans.dart';
export 'src/lending/shell/lendable_shell.dart';
export 'src/phone/ability.dart';
export 'src/phone/app_pages.dart';
export 'src/phone/body.dart';
export 'src/phone/clock_app.dart';
export 'src/phone/everyday.dart';
export 'src/phone/papers.dart';
export 'src/phone/personal.dart';
export 'src/phone/phone.dart';
export 'src/phone/phone_error.dart';
export 'src/phone/pictures.dart';
export 'src/phone/place.dart';
export 'src/phone/planned_notices.dart';
export 'src/phone/screen_control.dart';
export 'src/phone/sign_ins.dart';
export 'src/phone/web_view.dart';
export 'src/tools/device/host_status_tool.dart';
export 'src/tools/device_tools.dart';
export 'src/tools/health/health_summary.dart';
export 'src/tools/paper/pdf_tool.dart' show PdfTool;
export 'src/tools/phone_tool.dart';
export 'src/tools/phone_tools.dart';
export 'src/tools/screen/agent_chats.dart';
export 'src/tools/screen/protected_apps.dart';
export 'src/tools/screen/screen_permission.dart';
export 'src/tools/screen/screen_shade.dart' show questionsOfSystem, withPages;
export 'src/tools/screen/screen_tool.dart';
export 'src/tools/web/browser_tools.dart' show browserTools;
export 'src/tools/web/sound_sources.dart' show SoundFinder;
export 'src/tools/web/user_agents.dart';
export 'src/tools/web/web_addresses.dart' show HostLookup, WebAddresses;
