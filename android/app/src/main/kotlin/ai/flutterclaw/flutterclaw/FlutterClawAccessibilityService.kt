package ai.flutterclaw.flutterclaw

import ai.flutterclaw.flutterclaw.screen.ScreenService

/**
 * [ScreenService] by the name that version 1 of the app gave its service.
 *
 * Android keeps the switch of the user in a list of names, `enabled_accessibility_services`. An
 * update under the same name leaves the switch on, and the system connects the service again by
 * itself. Under another name the switch is off, and for an app that does not come from a store the
 * user has to allow restricted settings before they can turn it on. That is only asked by the page
 * with the switch, so whoever has it on needs no new permission. See `AccessState`.
 */
class FlutterClawAccessibilityService : ScreenService()
