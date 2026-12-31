package ai.flutterclaw.fc_native

import ai.flutterclaw.fc_native.apps.AppIntents
import ai.flutterclaw.fc_native.background.BackgroundReport
import ai.flutterclaw.fc_native.background.Leases
import ai.flutterclaw.fc_native.background.Pulse
import ai.flutterclaw.fc_native.background.Triggers
import ai.flutterclaw.fc_native.background.WakeAlarm
import ai.flutterclaw.fc_native.background.WakeWindow
import ai.flutterclaw.fc_native.builtin.BuiltIn
import ai.flutterclaw.fc_native.builtin.GeminiNano
import ai.flutterclaw.fc_native.core.EventOutbox
import ai.flutterclaw.fc_native.core.Permissions
import ai.flutterclaw.fc_native.core.Settings
import ai.flutterclaw.fc_native.device.DeviceApi
import ai.flutterclaw.fc_native.device.Steps
import ai.flutterclaw.fc_native.engine.ActivityCalls
import ai.flutterclaw.fc_native.engine.FcEngine
import ai.flutterclaw.fc_native.engine.Launches
import ai.flutterclaw.fc_native.engine.OpenIntents
import ai.flutterclaw.fc_native.engine.ShareReader
import ai.flutterclaw.fc_native.engine.UiState
import ai.flutterclaw.fc_native.engine.WindowFlags
import ai.flutterclaw.fc_native.hearing.Hearing
import ai.flutterclaw.fc_native.line.Line
import ai.flutterclaw.fc_native.line.MicrophoneSound
import ai.flutterclaw.fc_native.line.SystemLineSound
import ai.flutterclaw.fc_native.lock.Absences
import ai.flutterclaw.fc_native.lock.LockApi
import ai.flutterclaw.fc_native.lock.Owner
import ai.flutterclaw.fc_native.lock.WindowCover
import ai.flutterclaw.fc_native.network.Discovery
import ai.flutterclaw.fc_native.notices.Channels
import ai.flutterclaw.fc_native.notices.Conversations
import ai.flutterclaw.fc_native.notices.NoticeEvents
import ai.flutterclaw.fc_native.notices.Notices
import ai.flutterclaw.fc_native.notices.NoticesApi
import ai.flutterclaw.fc_native.notices.OldReminders
import ai.flutterclaw.fc_native.notices.Reminders
import ai.flutterclaw.fc_native.notices.Runs
import ai.flutterclaw.fc_native.openmodels.OpenModels
import ai.flutterclaw.fc_native.papers.Papers
import ai.flutterclaw.fc_native.pill.OverApps
import ai.flutterclaw.fc_native.pill.Pill
import ai.flutterclaw.fc_native.places.Places
import ai.flutterclaw.fc_native.places.SystemFences
import ai.flutterclaw.fc_native.playing.Playing
import ai.flutterclaw.fc_native.posted.Posted
import ai.flutterclaw.fc_native.sandbox.Sandbox
import ai.flutterclaw.fc_native.service.KeptNotice
import ai.flutterclaw.fc_native.service.ServiceController
import ai.flutterclaw.fc_native.service.ServiceHold
import ai.flutterclaw.fc_native.service.ServiceLog
import ai.flutterclaw.fc_native.service.ServiceNotice
import ai.flutterclaw.fc_native.status.MemoryWatch
import ai.flutterclaw.fc_native.status.NetworkState
import ai.flutterclaw.fc_native.status.PhoneInfo
import ai.flutterclaw.fc_native.status.StatusMonitor
import ai.flutterclaw.fc_native.surfaces.HomeWidget
import ai.flutterclaw.fc_native.surfaces.Shortcuts
import ai.flutterclaw.fc_native.voice.Speaker
import ai.flutterclaw.fc_native.voice.SpeechFiles
import ai.flutterclaw.fc_native.voice.SystemVoiceMachine
import android.Manifest.permission.RECORD_AUDIO
import android.Manifest.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings.Global
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.VisibleForTesting
import io.flutter.plugin.common.BinaryMessenger
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/**
 * Implemented by the `Application` of the app, which operates other apps with windows and texts of
 * its own. The process can start without an activity, so the application is the only place that is
 * always there in time.
 */
interface ScreenProvider {
    val screen: ScreenHostApi
    val overApps: OverApps
}

/**
 * Everything of this package that lives as long as the process, with or without Dart and with or
 * without a window. Android starts the process for an activity, the service, an alarm, a job, a
 * broadcast or a button of a notification; each of them comes here first. Main thread only.
 */
internal class FcNative private constructor(private val context: Context) {
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val settings = Settings(context)
    private val permissions = Permissions(context, settings)

    val ui = UiState()
    val engine = FcEngine(context)
    val events: EventOutbox<SystemEvent> = EventOutbox(stateOf = ::stateOf, onListening = ::listening)

    val openIntents = OpenIntents(context, settings)
    private val calls = ActivityCalls(ui)
    val shortcuts = Shortcuts(context, openIntents)
    val launches = Launches(
        events,
        openIntents,
        ShareReader(context),
        shortcuts,
        scope,
        Dispatchers.IO,
    )
    val windowFlags = WindowFlags(ui)
    val absences = Absences()
    private val cover = WindowCover(ui, windowFlags)

    private val channels = Channels(context)
    val widget = HomeWidget(context, settings, openIntents)
    private val serviceNotice =
        ServiceNotice(context, openIntents, channels, KeptNotice(context, settings, widget))
    val serviceLog: ServiceLog = ServiceLog(
        settings,
        isMeantToStay = { triggers.current.onBoot },
        bootCount = {
            Global.getInt(context.contentResolver, Global.BOOT_COUNT, 0).takeIf { it > 0 }
        },
    )
    val service = ServiceController(
        context,
        serviceNotice,
        engine,
        ui,
        events,
        serviceLog,
    )
    val serviceHold = ServiceHold(context, settings, main, onShutdown = { serviceLog.seen(isLast = true) })
    val leases = Leases(context.getSystemService(PowerManager::class.java), main, events)
    val wakeWindow = WakeWindow(context, main, leases) { service.isRunning || ui.isForeground }
    val alarm = WakeAlarm(context, settings)
    val triggers = Triggers(context, settings, service, serviceLog, main) { events.isListening }
    val pulse = Pulse(
        context,
        settings,
        isWanted = { !serviceLog.wasStoppedByUser && (triggers.current.onBoot || service.isRunning) },
        isServiceRunning = { service.isRunning },
    )
    private val background = BackgroundReport(context)

    private val network = NetworkState(context)
    private val status = StatusMonitor(context, main, network, ui) { events.send(StatusChanged(it)) }
    private val memory = MemoryWatch(context) {
        openModels.memoryLow()
        events.send(MemoryLow(it))
    }
    val discovery = Discovery(context, main, events)
    private val steps = Steps(context, settings, permissions, scope)

    val noticeEvents = NoticeEvents(settings)
    private val conversations = Conversations(shortcuts)
    val notices = Notices(context, channels, conversations, openIntents)
    val reminders = Reminders(context, settings, notices, OldReminders(context))
    val runs = Runs(context, main, channels, conversations, openIntents, serviceNotice)

    val playing = Playing(context, main, scope, openApp = { openIntents.pending(OpenIntents.Target.App) })

    val places = Places(settings, permissions, calls, SystemFences(context))

    private val sandbox = Sandbox(context, network)
    private val screen = (context as? ScreenProvider)?.screen
    val overApps = (context as? ScreenProvider)?.overApps ?: OverApps()
    val pill = Pill(context, main, settings, ui, openIntents, overApps)

    /** Android also lets an app open others whose accessibility service is on. */
    val posted = Posted(context, main) { ui.isForeground || screen?.access() == ScreenAccess.ON }
    private val info = PhoneInfo(
        context,
        hasSandbox = sandbox.isIncluded,
        hasScreenControl = screen != null && screen.access() != ScreenAccess.UNSUPPORTED,
    )

    init {
        launches.onNoticeOpened = { id, payload -> noticeEvents.opened(id, payload) }
        leases.onIdleChanged = wakeWindow::leasesChanged
        service.onRunning = { isRunning ->
            serviceHold.isServiceRunning = isRunning
            if (isRunning) pulse.wasRefused = false
            pulse.arm()
        }
        service.onRefused = { isRestart ->
            // After a restart by the system the pulse may still do it. Later than that it is hopeless.
            if (!isRestart) pulse.wasRefused = true
            pulse.arm()
        }
        triggers.onChanged = {
            if (triggers.current.onBoot) serviceLog.seen() else serviceLog.forget()
            pulse.arm()
        }
        ui.listen(calls)
        ui.listen(windowFlags)
        ui.listen(absences)
        ui.listen(cover)
        ui.listen(steps)
        ui.listen(
            object : UiState.Listener {
                override fun onAttached(isAttached: Boolean) = events.send(UiAttached(isAttached))

                override fun onForeground(isForeground: Boolean) {
                    if (isForeground) playing.userIsBack()
                    if (!isForeground || !serviceLog.wasStoppedByUser) return
                    serviceLog.userIsBack()
                    pulse.arm()
                }
            },
        )
    }

    /** Connects a running engine to the contracts in `pigeons/`. */
    fun attach(messenger: BinaryMessenger) {
        reminders.start()
        SystemHostApi.setUp(messenger, systemApi)
        NoticesHostApi.setUp(messenger, noticesApi)
        DeviceHostApi.setUp(messenger, deviceApi)
        PostedHostApi.setUp(messenger, posted)
        PlacesHostApi.setUp(messenger, places)
        PapersHostApi.setUp(messenger, papers)
        LockHostApi.setUp(messenger, lockApi)
        HearingHostApi.setUp(messenger, hearing)
        VoiceHostApi.setUp(messenger, speaker)
        LineHostApi.setUp(messenger, line)
        BuiltInHostApi.setUp(messenger, builtIn)
        PlayingHostApi.setUp(messenger, playing)
        SpeechFileHostApi.setUp(messenger, speechFiles)
        SandboxHostApi.setUp(messenger, sandbox.api)
        ScreenHostApi.setUp(messenger, screen)
        PillHostApi.setUp(messenger, pill)
        IntentsHostApi.setUp(messenger, AppIntents(context, opensFromAnywhere = ::opensFromAnywhere))
    }

    /** Android lets an app do this that operates others, or that may show itself above them. */
    private fun opensFromAnywhere() =
        overApps.service != null || android.provider.Settings.canDrawOverlays(context)

    fun detach(messenger: BinaryMessenger) {
        SystemHostApi.setUp(messenger, null)
        NoticesHostApi.setUp(messenger, null)
        DeviceHostApi.setUp(messenger, null)
        PostedHostApi.setUp(messenger, null)
        PlacesHostApi.setUp(messenger, null)
        PapersHostApi.setUp(messenger, null)
        LockHostApi.setUp(messenger, null)
        papers.closeAll()
        HearingHostApi.setUp(messenger, null)
        VoiceHostApi.setUp(messenger, null)
        SpeechFileHostApi.setUp(messenger, null)
        speaker.end()
        LineHostApi.setUp(messenger, null)
        line.stop()
        BuiltInHostApi.setUp(messenger, null)
        builtIn.stop()
        PlayingHostApi.setUp(messenger, null)
        playing.hide()
        SandboxHostApi.setUp(messenger, null)
        ScreenHostApi.setUp(messenger, null)
        PillHostApi.setUp(messenger, null)
        pill.hide()
        IntentsHostApi.setUp(messenger, null)
    }

    private val systemApi by lazy {
        SystemApi(
            this,
            info,
            status,
            background,
            SettingsPages(context, mayAskForExemption = permissions.isDeclared(REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)),
            Clipboard(context, ui),
            shortcuts,
            widget,
            discovery,
        )
    }
    private val noticesApi by lazy {
        NoticesApi(noticeEvents, channels, notices, runs, reminders, permissions, calls)
    }
    private val papers = Papers()
    private val lockApi by lazy { LockApi(Owner(context, ui, calls), absences, cover) }
    private val hearing by lazy { Hearing(context, permissions) }
    private val speaker = Speaker(main) { SystemVoiceMachine.open(context, it) }
    private val line = Line(main, ::allowMicrophone) { isCall ->
        if (isCall) SystemLineSound.open(context) else MicrophoneSound.open()
    }
    private val openModels by lazy { OpenModels.of(context, scope) }
    private val builtIn by lazy { BuiltIn(scope, openModels) { GeminiNano() } }
    private val speechFiles = SpeechFiles { SystemVoiceMachine.open(context, it) }
    private val deviceApi by lazy { DeviceApi(context, ui, calls, permissions, steps) }

    private suspend fun allowMicrophone(): Boolean {
        if (permissions.isGranted(RECORD_AUDIO)) return true
        val answer = calls.start("microphone", ActivityResultContracts.RequestPermission(), RECORD_AUDIO)
        if (answer != null) permissions.rememberAsked(RECORD_AUDIO)
        return permissions.isGranted(RECORD_AUDIO)
    }

    /** Something happened that Dart should know of and may have to work for. */
    fun wake(reason: NativeWakeReason, pending: BroadcastReceiver.PendingResult?) {
        events.send(Woken(reason))
        runDart(pending)
    }

    /**
     * Looks after the service, and lets Dart look after its connections. [pending] is finished here
     * or by [wake].
     */
    fun pulsed(pending: BroadcastReceiver.PendingResult?) {
        // Somebody has changed their mind since it was set, or the service that ran while the phone
        // charges has ended with its process. Then the job for the charger brings it back.
        if (!pulse.goesOn) {
            triggers.arm()
            pending?.finish()
            return
        }
        serviceLog.seen()
        serviceHold.review()
        val isRefused = !service.startFromBackground(NativeServiceStartReason.PULSE)
        // Once, so that it can tell the user. After that it would only cost energy.
        val isNews = isRefused && !pulse.wasRefused
        pulse.wasRefused = isRefused
        pulse.arm()
        if (isNews || !isRefused) wake(NativeWakeReason.PULSE, pending) else pending?.finish()
    }

    /**
     * Makes sure that Dart runs and has the time to look at what happened. [pending] comes from
     * `goAsync()` and is finished here.
     */
    fun runDart(pending: BroadcastReceiver.PendingResult?) {
        wakeWindow.open(pending)
        engine.start()
    }

    private fun stateOf(event: SystemEvent): Any? = when (event) {
        is StatusChanged -> StatusChanged::class
        is UiAttached -> UiAttached::class
        is MemoryLow -> MemoryLow::class
        else -> null
    }

    /** Nothing is watched while nobody listens. */
    private fun listening(isListening: Boolean) {
        if (isListening) {
            status.start()
            memory.start()
        } else {
            status.stop()
            memory.stop()
        }
    }

    companion object {
        @SuppressLint("StaticFieldLeak") // Holds the application, which lives as long as the process.
        private var instance: FcNative? = null

        fun of(context: Context): FcNative {
            check(Looper.myLooper() == Looper.getMainLooper()) { "Only for the main thread" }
            return instance ?: FcNative(context.applicationContext).also { instance = it }
        }

        /** Each test has an application of its own. */
        @VisibleForTesting
        fun forget() {
            instance = null
        }
    }
}
