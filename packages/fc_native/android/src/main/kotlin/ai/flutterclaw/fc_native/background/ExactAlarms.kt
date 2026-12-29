package ai.flutterclaw.fc_native.background

import android.app.AlarmManager
import android.os.Build

/** Android 13 and later give the permission with the installation. On Android 12 the user can take it away. */
internal val AlarmManager.mayBeExact get() = Build.VERSION.SDK_INT < 31 || canScheduleExactAlarms()
