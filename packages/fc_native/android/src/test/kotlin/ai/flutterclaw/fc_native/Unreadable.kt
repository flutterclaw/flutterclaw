package ai.flutterclaw.fc_native

import android.content.Intent
import android.os.Bundle
import android.os.Parcel
import android.os.Parcelable

/** What a class of another app looks like to us: it has a name, and nobody can make one. */
class Unreadable : Parcelable {
    override fun writeToParcel(parcel: Parcel, flags: Int) = Unit

    override fun describeContents() = 0
}

/** As it arrives from another process. */
internal fun Intent.sent(): Intent = passed(this, Intent.CREATOR)

internal fun Bundle.sent(): Bundle = passed(this, Bundle.CREATOR).also { it.classLoader = javaClass.classLoader }

private fun <T : Parcelable> passed(value: T, creator: Parcelable.Creator<T>): T {
    val parcel = Parcel.obtain()
    value.writeToParcel(parcel, 0)
    parcel.setDataPosition(0)
    // The parcel is not recycled: what is read later is still in it.
    return creator.createFromParcel(parcel)
}
