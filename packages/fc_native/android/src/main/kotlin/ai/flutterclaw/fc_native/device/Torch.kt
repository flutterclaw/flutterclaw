package ai.flutterclaw.fc_native.device

import ai.flutterclaw.fc_native.core.Failures
import android.content.Context
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager

internal class Torch(private val context: Context) {
    fun set(isOn: Boolean) {
        val cameras = context.getSystemService(CameraManager::class.java)
        try {
            val camera = cameras.cameraIdList.firstOrNull {
                cameras.getCameraCharacteristics(it).get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
            } ?: throw Failures.unsupported("This phone has no light")
            cameras.setTorchMode(camera, isOn)
        } catch (error: CameraAccessException) {
            // Another app uses the camera, which it does not share.
            throw Failures.failed(error.message)
        }
    }
}
