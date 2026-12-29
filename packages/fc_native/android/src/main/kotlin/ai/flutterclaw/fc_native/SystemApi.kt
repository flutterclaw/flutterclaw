package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.background.BackgroundReport
import ai.flutterclaw.fc_native.core.reporting
import ai.flutterclaw.fc_native.network.Discovery
import ai.flutterclaw.fc_native.status.PhoneInfo
import ai.flutterclaw.fc_native.status.StatusMonitor
import ai.flutterclaw.fc_native.surfaces.HomeWidget
import ai.flutterclaw.fc_native.surfaces.Shortcuts

/** The contract of the process and the phone. Everything it uses outlives the engine. */
internal class SystemApi(
    private val native: FcNative,
    private val info: PhoneInfo,
    private val status: StatusMonitor,
    private val background: BackgroundReport,
    private val settingsPages: SettingsPages,
    private val clipboard: Clipboard,
    private val shortcuts: Shortcuts,
    private val widget: HomeWidget,
    private val discovery: Discovery,
) : SystemHostApi {
    override fun events() = native.events.events

    override fun info(): NativeInfo = info.info()

    /** Play tells an app nothing about the country of the account. */
    override suspend fun storeCountry(): String? = null

    override fun status(): NativeStatus = status.read()

    override fun resources(): NativeResources = reporting { info.resources() }

    override fun hasUi() = native.ui.isAttached

    override fun takeLaunch() = native.launches.take()

    override suspend fun acquireLease(lease: NativeLease) = reporting { native.leases.acquire(lease) }

    /** Android shows no progress for a wake lock. The notification of a run has its own. */
    override fun reportProgress(leaseId: String, done: Long, total: Long, subtitle: String) = Unit

    override fun releaseLease(leaseId: String) = native.leases.release(leaseId)

    override fun scheduleWake(atMillis: Long?) = reporting { native.alarm.schedule(atMillis) }

    override suspend fun startService(notice: NativeServiceNotice) = native.service.start(notice)

    override fun updateService(notice: NativeServiceNotice) = native.service.update(notice)

    override fun stopService() = native.service.stop()

    override fun isServiceRunning() = native.service.isRunning

    override fun wasServiceStoppedByUser() = native.serviceLog.wasStoppedByUser

    override fun setServiceTriggers(triggers: NativeServiceTriggers) {
        native.triggers.current = triggers
    }

    override fun setServiceUpkeep(upkeep: NativeServiceUpkeep) {
        native.serviceHold.wanted = upkeep.hold
        native.pulse.minutes = upkeep.pulseMinutes
    }

    override fun serviceRun() = native.serviceLog.run

    override fun askForBatteryExemption() = settingsPages.askForExemption()

    override fun backgroundLimits() = background.limits()

    override fun lastExit() = background.lastExit()

    override fun openSettings(page: NativeSettingsPage) = settingsPages.open(page)

    override fun hasClipboardFiles() = reporting { clipboard.hasFiles() }

    override suspend fun clipboardFiles(directory: String) = clipboard.files(directory)

    override fun copyText(text: String, isSecret: Boolean) = reporting { clipboard.copy(text, isSecret) }

    override fun setKeepAwake(on: Boolean) {
        native.windowFlags.keepsAwake = on
    }

    /** The service of Android needs no sound. */
    override fun setSoundUse(use: NativeSoundUse) = Unit

    override fun setScreenDimmed(on: Boolean) {
        native.windowFlags.isDimmed = on
    }

    override fun setPrivateScreen(on: Boolean) {
        native.windowFlags.isPrivate = on
    }

    override fun setShortcuts(shortcuts: List<NativeShortcut>) = reporting { this.shortcuts.set(shortcuts) }

    override fun updateWidget(state: NativeWidgetState) = reporting { widget.update(state) }

    /** Android offers agents through [setShortcuts]. */
    override fun setDirectory(agents: List<NativeAgentEntry>, routines: List<NativeRoutineEntry>) = Unit

    /** Android never asks. */
    override fun answerRequest(id: String, outcome: NativeRequestOutcome, text: String) = Unit

    override fun startDiscovery(type: String) = reporting { discovery.start(type) }

    override fun stopDiscovery(type: String) = discovery.stop(type)

    override fun announce(type: String, name: String, port: Long, txt: Map<String, String>) =
        reporting { discovery.announce(type, name, port.toInt(), txt) }

    override fun stopAnnouncing() = discovery.stopAnnouncing()
}
