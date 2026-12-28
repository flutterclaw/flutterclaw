package ai.flutterclaw.fc_native.core

import android.content.Intent
import android.os.Bundle
import android.util.Log

/**
 * Until Android 12 a bundle is unpacked as a whole when somebody reads the first value, and a
 * class in it that only the other app knows makes that fail. The values before it are there the
 * next time, so this takes the failure in the place of whoever reads first.
 */
internal fun Bundle.unpacked(): Bundle = apply { unpack { isEmpty } }

/** See [unpacked]. `getExtras` would unpack only a copy. */
internal fun Intent.unpackExtras() = unpack { hasExtra("") }

private inline fun unpack(read: () -> Unit) = try {
    read()
} catch (error: RuntimeException) {
    Log.w("Extras", "Another app sent what cannot be read", error)
    Unit
}
