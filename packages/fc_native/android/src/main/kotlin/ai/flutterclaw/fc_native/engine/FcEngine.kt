package ai.flutterclaw.fc_native.engine

import android.content.Context
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint

/**
 * The one Flutter engine of the process.
 *
 * Whoever needs Dart first creates it: the activity, the service, an alarm or a button of a
 * notification. From then on it lives as long as the process, so that everybody talks to the
 * same runtime and nothing is initialized twice. Main thread only.
 */
internal class FcEngine(
    private val context: Context,
    private val create: (arguments: Array<String>, waitsForRestoration: Boolean) -> FlutterEngine =
        { arguments, waits ->
            FlutterEngine(context, arguments, true, waits)
        },
) {
    private var engine: FlutterEngine? = null

    val isRunning get() = engine != null

    /**
     * Returns the engine and runs `main()` if nobody did before. [arguments] reach the Dart VM
     * only the first time. With [forUi] the framework asks the activity for its saved state
     * before it builds the first frame.
     */
    fun start(arguments: Array<String> = emptyArray(), forUi: Boolean = false): FlutterEngine {
        engine?.let { return it }
        val created = create(arguments, forUi)
        engine = created
        created.dartExecutor.executeDartEntrypoint(DartEntrypoint.createDefault())
        return created
    }
}
