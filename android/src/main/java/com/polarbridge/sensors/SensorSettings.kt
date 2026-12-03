package com.polarbridge.sensors

import android.util.Log
import com.polar.sdk.api.PolarBleApi
import com.polar.sdk.api.model.PolarSensorSetting
import io.reactivex.rxjava3.core.Flowable
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.rx3.rxSingle

class SensorSettings(
  private val api: PolarBleApi,
  private val TAG: String = "SensorSettings"
) {
  fun requestStreamSettings(
    identifier: String,
    feature: PolarBleApi.PolarDeviceDataType
  ): Flowable<PolarSensorSetting> = rxSingle {
    val available = api.requestStreamSettings(identifier, feature)
    check(available.settings.isNotEmpty()) { "Settings are not available" }

    Log.d(TAG, "Feature $feature available settings ${available.settings}")
    try {
      val full = api.requestFullStreamSettings(identifier, feature)
      Log.d(TAG, "Feature $feature all settings ${full.settings}")
    } catch (error: CancellationException) {
      throw error
    } catch (error: Exception) {
      Log.w(TAG, "Full stream settings are not available for feature $feature", error)
    }
    available
  }.toFlowable()
}
