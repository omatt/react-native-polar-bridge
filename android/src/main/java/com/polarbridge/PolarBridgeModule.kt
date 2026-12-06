package com.polarbridge

import android.util.Log
import com.facebook.react.bridge.*
import com.facebook.react.module.annotations.ReactModule
import com.polar.sdk.api.PolarBleApi
import com.polar.sdk.api.PolarBleApiCallback
import com.polar.sdk.api.PolarBleApiDefaultImpl
import com.polar.sdk.api.errors.PolarInvalidArgument
import com.polar.sdk.api.model.*
import com.polarbridge.sensors.*
import io.reactivex.rxjava3.disposables.Disposable
import io.reactivex.rxjava3.android.schedulers.AndroidSchedulers
import com.polar.androidcommunications.api.ble.model.DisInfo
import com.facebook.react.modules.core.DeviceEventManagerModule
import com.polar.androidcommunications.api.ble.model.gatt.client.ChargeState
import java.io.File
import java.io.IOException
import java.time.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.rx3.asFlowable
import kotlinx.coroutines.rx3.rxCompletable
import kotlinx.coroutines.rx3.rxSingle

@ReactModule(name = PolarBridgeModule.NAME)
class PolarBridgeModule(reactContext: ReactApplicationContext) :
  NativePolarBridgeSpec(reactContext) {
  private val reactContext: ReactApplicationContext = reactContext
  private val SENSOR_BUFFER_MS = 10_000L

  override fun getName(): String {
    return NAME
  }

  // ATTENTION! Replace with the device ID from your device.
  private var deviceId = "B4291522"

  private var scanDisposable: Disposable? = null

  private val fileTransfers = PolarFileTransfers()

  private suspend fun listOfflineRecordings(deviceId: String): List<PolarOfflineRecordingEntry> =
    fileTransfers.list { api.listOfflineRecordings(deviceId) }

  private val api: PolarBleApi by lazy {
    // Notice all features are enabled
    PolarBleApiDefaultImpl.defaultImplementation(
      reactApplicationContext.applicationContext,
      setOf(
        PolarBleApi.PolarBleSdkFeature.FEATURE_HR,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_SDK_MODE,
        PolarBleApi.PolarBleSdkFeature.FEATURE_BATTERY_INFO,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_H10_EXERCISE_RECORDING,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_OFFLINE_RECORDING,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_ONLINE_STREAMING,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_DEVICE_TIME_SETUP,
        PolarBleApi.PolarBleSdkFeature.FEATURE_DEVICE_INFO,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_LED_ANIMATION
      )
    )
  }

  private val hrManager: HrStreamManager by lazy { HrStreamManager(api, ::sendEvent) }
  private val sensorSettings: SensorSettings by lazy { SensorSettings(api) }
  private val accManager: AccStreamManager by lazy { AccStreamManager(api, ::sendEvent) }
  private val gyrManager: GyrStreamManager by lazy { GyrStreamManager(api, ::sendEvent) }
  private val ppgManager: PpgStreamManager by lazy { PpgStreamManager(api, ::sendEvent) }

  override fun connectToDevice(deviceId: String, promise: Promise) {
    var connectedId: String? = null
    var battery: Int? = null
    var isResolved = false // Guard to ensure we only resolve once
    api.setApiCallback(object : PolarBleApiCallback() {
      override fun deviceConnected(polarDeviceInfo: PolarDeviceInfo) {
        Log.d("Polar", "Connected: ${polarDeviceInfo.deviceId}")
        connectedId = polarDeviceInfo.deviceId
        runResolve()
      }

      override fun disInformationReceived(identifier: String, disInfo: DisInfo) {}

      override fun htsNotificationReceived(
        identifier: String,
        data: PolarHealthThermometerData
      ) {}

      override fun batteryLevelReceived(identifier: String, level: Int) {
        Log.d("Polar", "Battery for $identifier: $level%")
        battery = level
        runResolve()
      }

      private fun runResolve() {
        if (connectedId != null && battery != null && !isResolved) {
          isResolved = true
          val map : WritableMap = Arguments.createMap() // Create map ONLY when ready
          map.putString("connectedDeviceId", connectedId)
          map.putInt("batteryLevel", battery)
          promise.resolve(map)
        }
      }
    })
    Log.e(TAG, "Connect device: $deviceId ")
    try {
      api.connectToDevice(deviceId)
    } catch (polarInvalidArgument: PolarInvalidArgument) {
      Log.e(TAG, "Failed to connect to device. Reason $polarInvalidArgument ")
      promise.reject("INVALID_ARGUMENT", "Invalid device ID", polarInvalidArgument)
    }
  }

  override fun disconnectFromDevice(deviceId: String) {
    Log.e(TAG, "Disconnect device: $deviceId ")
    try {
      api.disconnectFromDevice(deviceId)
    } catch (polarInvalidArgument: PolarInvalidArgument) {
      Log.e(TAG, "Failed to disconnect from device. Reason $polarInvalidArgument ")
    }
  }

  override fun getBatteryLevel(deviceId: String, promise: Promise) {
    val batteryLevel = api.getBatteryLevel(deviceId)
    Log.d("Polar", "Battery Level: $batteryLevel")
    val map: WritableMap = Arguments.createMap()
    map.putInt("batteryLevel", batteryLevel)
    promise.resolve(map)
  }

  override fun getChargerState(deviceId: String, promise: Promise) {
    val chargerState : ChargeState = api.getChargerState(deviceId)
    Log.d("Polar", "Charger State: ${chargerState.name}")
    val map: WritableMap = Arguments.createMap()
    map.putString("chargerState", "$chargerState")
    promise.resolve(map)
  }

  override fun enableSdkMode(deviceId: String) {
    Log.e(TAG, "Enable SDK Mode device: $deviceId ")
    try {
      // Dispose all existing streams. SDK mode enable command stops all the streams
      // but client is not informed. This is workaround for the bug.
      disposeAllStreams()
      rxCompletable { api.enableSDKMode(deviceId) }
        .subscribe(
          { Log.d(TAG, "SDK mode enabled for $deviceId") },
          { error -> Log.e(TAG, "Failed to enable SDK mode for $deviceId", error) }
        )
    } catch (polarInvalidArgument: PolarInvalidArgument) {
      Log.e(TAG, "Failed to enable SDK mode on device. Reason $polarInvalidArgument ")
    }
  }

  override fun disableSdkMode(deviceId: String) {
    Log.e(TAG, "Disable SDK Mode device: $deviceId ")
    try {
      rxCompletable { api.disableSDKMode(deviceId) }
        .subscribe(
          { Log.d(TAG, "SDK mode disabled for $deviceId") },
          { error -> Log.e(TAG, "Failed to disable SDK mode for $deviceId", error) }
        )
    } catch (polarInvalidArgument: PolarInvalidArgument) {
      Log.e(TAG, "Failed to disable SDK mode on device. Reason $polarInvalidArgument ")
    }
  }

  val recordingKey = PolarRecordingSecret(
    byteArrayOf(
      0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09,
      0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07
    )
  )

  override fun setPolarRecordingTrigger(deviceId: String, recordingMode: Double, features: ReadableArray) {
    Log.e(TAG, "Set Offline Recording Trigger on device: $deviceId, Recording Mode: $recordingMode")

    // Placeholder recording secret key for Offline Recording
    // Use to encrypt/decrypt offline recordings

    // Check for configured trigger mode
    val recordingTrigger = when (recordingMode.toInt()) {
      0 -> PolarOfflineRecordingTriggerMode.TRIGGER_DISABLED
      1 -> PolarOfflineRecordingTriggerMode.TRIGGER_SYSTEM_START
      2 -> PolarOfflineRecordingTriggerMode.TRIGGER_EXERCISE_START
      else -> PolarOfflineRecordingTriggerMode.TRIGGER_DISABLED
    }

    try {
      val triggerSettings = PolarOfflineRecordingTrigger(
        triggerMode = recordingTrigger,
        triggerFeatures = buildTriggerFeatures(features),
      )

      // Secret Key is optional, can be implemented if needed, currently set to null
      rxCompletable { api.setOfflineRecordingTrigger(deviceId, triggerSettings, recordingKey) }
        .observeOn(AndroidSchedulers.mainThread())
        .subscribe(
          {
            Log.d(TAG, "Offline Recording Trigger set successfully for device: $deviceId")
            rxSingle { api.getOfflineRecordingTriggerSetup(deviceId) }
              .observeOn(AndroidSchedulers.mainThread())
              .subscribe(
                { trigger ->
                  Log.d(TAG, "Offline recording trigger fetched: ${trigger.triggerMode}, ${trigger.triggerFeatures}")
                },
                { error -> Log.e(TAG, "Error fetching trigger for $deviceId", error) }
              )
          },
          { error ->
            Log.e(TAG, "Failed to set trigger: ${error.localizedMessage}", error)
          }
        )

    } catch (polarInvalidArgument: PolarInvalidArgument) {
      Log.e(TAG, "Failed to set Offline Recording Trigger on device. Reason $polarInvalidArgument ")
    }
  }

  override fun fetchOfflineRecordings(deviceId: String, promise: Promise) {
    rxSingle {
      val entries = listOfflineRecordings(deviceId)
      Arguments.createArray().apply {
        entries.forEach { entry ->
          pushMap(Arguments.createMap().apply {
            putDouble("recTimestamp", entry.date.toInstant(ZoneOffset.UTC).toEpochMilli().toDouble())
            putString("path", entry.path)
            putDouble("size", entry.size.toDouble())
          })
        }
      }
    }.subscribe(
      { promise.resolve(it) },
      { rejectOfflineTransfer(promise, "FETCH_RECORDING_ERROR", it) }
    )
  }

  override fun downloadOfflineRecording(
    deviceId: String,
    recordingPath: String,
    destinationPath: String?,
    promise: Promise
  ) {
    rxSingle {
      require(recordingPath.isNotBlank()) { "A recording path is required" }
      val destination = offlineRecordingDestination(reactContext.filesDir, destinationPath)
      val (entry, recording) = retryOfflineTransfer(
        isReady = {
          api.isFeatureReady(deviceId, PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_OFFLINE_RECORDING)
        }
      ) {
        val entry = findOfflineRecording(listOfflineRecordings(deviceId), recordingPath)
        entry to fileTransfers.run { api.getOfflineRecord(deviceId, entry, recordingKey) }
      }
      withContext(Dispatchers.IO) {
        try {
          writeOfflineFile(destination) { writer -> writeOfflineRecording(writer, entry, recording) }
        } catch (error: IOException) {
          throw OfflineRecordingFileError(destination, error)
        } catch (error: SecurityException) {
          throw OfflineRecordingFileError(destination, error)
        }
      }
      destination.absolutePath
    }.subscribe(
      { promise.resolve(it) },
      { rejectOfflineTransfer(promise, "DOWNLOAD_RECORDING_ERROR", it) }
    )
  }

  private fun rejectOfflineTransfer(promise: Promise, fallbackCode: String, error: Throwable) {
    val code = when {
      isOfflineDisconnect(error) -> "DEVICE_DISCONNECTED"
      error is OfflineRecordingNotFound -> "RECORDING_NOT_FOUND"
      error is PolarInvalidArgument || error is IllegalArgumentException -> "INVALID_ARGUMENT"
      error is OfflineRecordingFileError -> "DOWNLOAD_FILE_ERROR"
      else -> fallbackCode
    }
    val message = if (code == "DEVICE_DISCONNECTED") {
      "Polar device disconnected. Reconnect and retry the offline recording operation."
    } else {
      error.message ?: "Offline recording operation failed"
    }
    promise.reject(code, message, error)
  }

  override fun startOfflineRecording(deviceId: String, features: ReadableArray, promise: Promise) {
    val settings = buildTriggerFeatures(features)
    runRecordingCommands(settings, promise, "start") { type, setting ->
      api.startOfflineRecording(deviceId, type, setting, recordingKey)
    }
  }

  override fun stopOfflineRecording(deviceId: String, features: ReadableArray, promise: Promise) {
    val settings = buildTriggerFeatures(features)
    runRecordingCommands(settings, promise, "stop") { type, _ ->
      api.stopOfflineRecording(deviceId, type)
    }
  }

  private fun runRecordingCommands(
    settings: Map<PolarBleApi.PolarDeviceDataType, PolarSensorSetting?>,
    promise: Promise,
    action: String,
    command: suspend (PolarBleApi.PolarDeviceDataType, PolarSensorSetting?) -> Unit
  ) {
    rxCompletable {
      var firstFailure: Exception? = null
      for ((type, setting) in settings) {
        try {
          command(type, setting)
          Log.d(TAG, "Offline recording $action completed for $type")
        } catch (error: CancellationException) {
          throw error
        } catch (error: Exception) {
          Log.e(TAG, "Failed to $action offline recording for $type", error)
          if (firstFailure == null) firstFailure = error
        }
      }
      firstFailure?.let { throw it }
    }.observeOn(AndroidSchedulers.mainThread())
      .subscribe(
        { promise.resolve(Arguments.createMap().apply { putString("result", "completed") }) },
        { error -> promise.reject("error", "Failed to $action offline recording", error) }
      )
  }

  override fun downloadOfflineRecordings(deviceId: String) {
    rxCompletable(Dispatchers.Main) {
      for (entry in listOfflineRecordings(deviceId)) {
        try {
          val recording = fileTransfers.run {
            api.getOfflineRecord(deviceId, entry, recordingKey)
          }
          Log.d(TAG, "Recording ${entry.path} downloaded. Size: ${entry.size}")
          emitOfflineRecording(recording)
        } catch (error: CancellationException) {
          throw error
        } catch (error: Exception) {
          Log.e(TAG, "Failed to download recording ${entry.path}", error)
        }
      }
    }.subscribe(
      { Log.d(TAG, "Download recordings complete") },
      { error -> Log.e(TAG, "Failed to list recordings for download", error) }
    )
  }

  private fun emitOfflineRecording(recording: PolarOfflineRecordingData) {
    when (recording) {
      is PolarOfflineRecordingData.HrOfflineRecording -> {
        Log.d(TAG, "HR Offline Recording started at ${recording.startTime
          .toInstant(ZoneOffset.UTC)
          .toEpochMilli()}")
        var index = 0;
        val intervalInMs = 1000; // 1Hz
        val firstSampleDateUTC = recording.startTime
          .toInstant(ZoneOffset.UTC)
          .toEpochMilli() + intervalInMs
        for (sample in recording.data.samples) {
          val unixTimestamp = firstSampleDateUTC + intervalInMs * index++;
          val timestamp = Instant.ofEpochMilli(unixTimestamp)
          Log.d(TAG, "HR data: ${timestamp} hr: ${sample.hr} correctedHr: ${sample.correctedHr} ppgQuality: ${sample.ppgQuality} entry $index of ${recording.data.samples.size}")

          val event: WritableMap = Arguments.createMap()
          event.putString("data", OfflineRecording.HR.name)
          event.putInt("hr", sample.hr)
          event.putInt("correctedHr", sample.correctedHr)
          event.putInt("ppgQuality", sample.ppgQuality)
          event.putDouble("size", recording.data.samples.size.toDouble()) // Use to track data transfer progress
          event.putDouble("timestamp", unixTimestamp.toDouble())
          sendEvent("PolarOfflineRecording", event)
        }
      }
      is PolarOfflineRecordingData.AccOfflineRecording -> {
        Log.d(TAG, "ACC Offline Recording started at ${recording.startTime.toInstant(ZoneOffset.UTC)
          .toEpochMilli()}")
        var index = 0;
        for (sample in recording.data.samples) {
          Log.d(TAG, "ACC data: time: ${sample.timeStamp} X: ${sample.x} Y: ${sample.y} Z: ${sample.z} entry ${++index} of ${recording.data.samples.size}")

          val event: WritableMap = Arguments.createMap()
          event.putString("data", OfflineRecording.ACC.name)
          event.putInt("accX", sample.x)
          event.putInt("accY", sample.y)
          event.putInt("accZ", sample.z)
          event.putDouble("size", recording.data.samples.size.toDouble())
          event.putDouble("timestamp", sample.timeStamp.toDouble())
          sendEvent("PolarOfflineRecording", event)
        }
      }
      is PolarOfflineRecordingData.GyroOfflineRecording -> {
        Log.d(TAG, "GYRO Offline Recording started at ${recording.startTime.toInstant(ZoneOffset.UTC)
          .toEpochMilli()}")
        var index = 0;
        for (sample in recording.data.samples) {
          Log.d(TAG, "GYRO data: ${sample.timeStamp} X: ${sample.x} Y: ${sample.y} Z: ${sample.z} entry ${++index} of ${recording.data.samples.size}")

          val event: WritableMap = Arguments.createMap()
          event.putString("data", OfflineRecording.GYRO.name)
          event.putString("gyrX", "${sample.x}")
          event.putString("gyrY", "${sample.y}")
          event.putString("gyrZ", "${sample.z}")
          event.putDouble("size", recording.data.samples.size.toDouble())
          event.putDouble("timestamp", sample.timeStamp.toDouble())
          sendEvent("PolarOfflineRecording", event)
        }
      }
      is PolarOfflineRecordingData.PpgOfflineRecording -> {
        Log.d(TAG, "PPG Offline Recording started at ${recording.startTime.toInstant(ZoneOffset.UTC)
          .toEpochMilli()}")
        var index = 0;
        for (sample in recording.data.samples) {
          Log.d(TAG, "PPG data: ${sample.timeStamp} ppg0 ${sample.channelSamples[0]} ppg1 ${sample.channelSamples[1]} ppg2 ${sample.channelSamples[2]} ambient ${sample.channelSamples[3]} entry ${++index} of ${recording.data.samples.size}")

          val event: WritableMap = Arguments.createMap()
          event.putString("data", OfflineRecording.PPG.name)
          event.putString("ppg0", "${sample.channelSamples[0]}")
          event.putString("ppg1", "${sample.channelSamples[1]}")
          event.putString("ppg2", "${sample.channelSamples[2]}")
          event.putString("ambient", "${sample.channelSamples[3]}")
          event.putDouble("size", recording.data.samples.size.toDouble())
          event.putDouble("timestamp", sample.timeStamp.toDouble())
          sendEvent("PolarOfflineRecording", event)
        }
      }
      else -> {
        Log.d(TAG, "Recording type is not yet implemented")
      }
    }
  }

  override fun deleteAllOfflineRecordings(deviceId: String) {
    rxCompletable {
      val entries = listOfflineRecordings(deviceId)
      var deleted = 0
      for (entry in entries) {
        try {
          fileTransfers.run { api.removeOfflineRecord(deviceId, entry) }
          Log.d(TAG, "Recording file ${++deleted} out of ${entries.size} deleted")
        } catch (error: CancellationException) {
          throw error
        } catch (error: Exception) {
          Log.e(TAG, "Failed to delete recording ${entry.path}", error)
        }
      }
    }.subscribe(
      { Log.d(TAG, "Delete all recordings complete") },
      { error -> Log.e(TAG, "Failed to list recordings for deletion", error) }
    )
  }

  // Sets the date time on the Polar device
  override fun setDeviceTime(deviceId: String) {
    val now = LocalDateTime.now()
    Log.e(TAG, "Set device: $deviceId time to ${now}")
    try {
      rxCompletable { fileTransfers.run { api.setLocalTime(deviceId, now) } }
        .observeOn(AndroidSchedulers.mainThread())
        .subscribe(
          {
            val timeSetString = "time ${now} set to device"
            Log.d(TAG, timeSetString)
          },
          { error: Throwable -> Log.e(TAG, "set time failed: $error") }
        )
    } catch(polarInvalidArgument: PolarInvalidArgument){
      Log.e(TAG, "Failed to set device time. Reason $polarInvalidArgument ")
    }
  }

  override fun getDeviceTime(deviceId: String, promise: Promise) {
    Log.e(TAG, "Get Devices Time")
    rxSingle { fileTransfers.run { api.getLocalTimeWithZone(deviceId).toInstant() } }
      .observeOn(AndroidSchedulers.mainThread())
      .subscribe(
        { instant ->
          val map: WritableMap = Arguments.createMap()
          map.putString("time", instant.toString())
          // Long not supported, use double as workaround
          // See: https://github.com/facebook/react-native/issues/9685
          map.putDouble("timeMs", instant.toEpochMilli().toDouble())
          promise.resolve(map)
        },
        { error: Throwable ->
          Log.e(TAG, "get time failed: $error")
          promise.reject("GET_DEVICE_TIME_ERROR", "Failed to get device time", error)
        }
      )
  }

  override fun getDiskSpace(deviceId: String, promise: Promise) {
    Log.e(TAG, "Get Disk Space")
    rxSingle { fileTransfers.run { api.getDiskSpace(deviceId) } }
      .observeOn(AndroidSchedulers.mainThread())
      .subscribe(
        { diskSpace ->
          Log.d(TAG, "Disk space left: ${diskSpace.freeSpace}/${diskSpace.totalSpace} Bytes")
          // Long not supported, use double as workaround
          // See: https://github.com/facebook/react-native/issues/9685
          val map: WritableMap = Arguments.createMap()
          map.putDouble("freeSpace", diskSpace.freeSpace.toDouble())
          map.putDouble("totalSpace", diskSpace.totalSpace.toDouble())
          promise.resolve(map)
        },
        { error: Throwable ->
          Log.e(TAG, "Get disk space failed: $error")
          promise.reject("GET_DISK_SPACE_ERROR", "Failed to get device disk space", error)
        }
      )
  }

  override fun doFactoryReset(deviceId: String) {
    try {
      rxCompletable { fileTransfers.run { api.doFactoryReset(deviceId, preservePairingInformation = true) } }
        .observeOn(AndroidSchedulers.mainThread())
        .subscribe(
          {
            Log.d(TAG, "send do factory reset to device")
          },
          { error: Throwable -> Log.e(TAG, "doFactoryReset() failed: $error") }
        )
    } catch(polarInvalidArgument: PolarInvalidArgument){
      Log.e(TAG, "Failed to do factory reset. Reason $polarInvalidArgument ")
    }
  }

  override fun scanDevices() {
    Log.e(TAG, "Scan Devices")
    val isDisposed = scanDisposable?.isDisposed ?: true
    if (isDisposed) {
      scanDisposable = api.searchForDevice().asFlowable()
        .observeOn(AndroidSchedulers.mainThread())
        .subscribe(
          { polarDeviceInfo: PolarDeviceInfo ->
            Log.d(TAG, "polar device found id: " + polarDeviceInfo.deviceId + " address: " + polarDeviceInfo.address + " rssi: " + polarDeviceInfo.rssi + " name: " + polarDeviceInfo.name + " isConnectable: " + polarDeviceInfo.isConnectable)

            val device = Arguments.createMap().apply {
              putString("deviceId", polarDeviceInfo.deviceId)
              putString("address", polarDeviceInfo.address)
              putInt("rssi", polarDeviceInfo.rssi)
              putString("name", polarDeviceInfo.name)
              putBoolean("isConnectable", polarDeviceInfo.isConnectable)
            }
            sendEvent("onDeviceFound", device)
          },
          { error: Throwable ->
            Log.e(TAG, "Device scan failed. Reason $error")
            sendEvent("onScanError", Arguments.createMap().apply {
              putString("message", error.message)
            })
          },
          {
            Log.d(TAG, "complete")
          }
        )
    } else {
      scanDisposable?.dispose()
      Log.d(TAG, "Device scan stopped")
    }
  }

  override fun fetchHrData(deviceId: String, ms: Double?) {
    hrManager.fetchHrData(deviceId, ms, SENSOR_BUFFER_MS)
  }

  override fun fetchAccData(deviceId: String, ms: Double?) {
    accManager.fetchAccData(deviceId, sensorSettings, ms, SENSOR_BUFFER_MS)
  }

  override fun fetchGyrData(deviceId: String, ms: Double?) {
    gyrManager.fetchGyrData(deviceId, sensorSettings, ms, SENSOR_BUFFER_MS)
  }

  override fun fetchPpgData(deviceId: String, ms: Double?) {
    ppgManager.fetchPpgData(deviceId, sensorSettings, ms, SENSOR_BUFFER_MS)
  }

  fun buildTriggerFeatures(features: ReadableArray): Map<PolarBleApi.PolarDeviceDataType, PolarSensorSetting?> {
    // Convert ReadableArray to List<String>
    val featureList = List(features.size()) { index -> features.getString(index).orEmpty() }

    // Prepare the trigger feature map
    val triggerFeatures = mutableMapOf<PolarBleApi.PolarDeviceDataType, PolarSensorSetting?>()

    for (feature in featureList) {
      when (feature) {
        "OfflineHR" -> {
          Log.d(TAG, "Configuring OfflineHR settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.HR] = null
        }

        "OfflineACC" -> {
          Log.d(TAG, "Configuring OfflineACC settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.ACC] = PolarSensorSetting(
            mapOf(
              PolarSensorSetting.SettingType.SAMPLE_RATE to 52,
              PolarSensorSetting.SettingType.RESOLUTION to 16,
              PolarSensorSetting.SettingType.RANGE to 8,
              PolarSensorSetting.SettingType.CHANNELS to 3
            )
          )
        }

        "OfflineGYR" -> {
          Log.d(TAG, "Configuring OfflineGYR settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.GYRO] = PolarSensorSetting(
            mapOf(
              PolarSensorSetting.SettingType.SAMPLE_RATE to 52,
              PolarSensorSetting.SettingType.RESOLUTION to 16,
              PolarSensorSetting.SettingType.RANGE to 2000,
              PolarSensorSetting.SettingType.CHANNELS to 3
            )
          )
        }

        "OfflinePPG" -> {
          Log.d(TAG, "Configuring OfflinePPG settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.PPG] = PolarSensorSetting(
            mapOf(
              PolarSensorSetting.SettingType.SAMPLE_RATE to 55,
              PolarSensorSetting.SettingType.RESOLUTION to 22,
              PolarSensorSetting.SettingType.CHANNELS to 4
            )
          )
        }

        "OfflineMAG" -> {
          Log.d(TAG, "Configuring OfflineMAG settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.MAGNETOMETER] = PolarSensorSetting(
            mapOf(
              PolarSensorSetting.SettingType.SAMPLE_RATE to 10,
              PolarSensorSetting.SettingType.RESOLUTION to 16,
              PolarSensorSetting.SettingType.RANGE to 50,
              PolarSensorSetting.SettingType.CHANNELS to 3
            )
          )
        }

        "OfflinePPI" -> {
          Log.d(TAG, "Configuring OfflinePPI settings")
          triggerFeatures[PolarBleApi.PolarDeviceDataType.PPI] = null
        }

        else -> {
          Log.d(TAG, "Unknown feature: $feature")
        }
      }
    }

    return triggerFeatures
  }

  override fun disposeHrStream(){
    hrManager.disposeHrStream()
  }

  override fun disposeAccStream(){
    accManager.disposeAccStream()
  }

  override fun disposeGyrStream(){
    gyrManager.disposeGyrStream()
  }

  override fun disposePpgStream(){
    ppgManager.disposePpgStream()
  }

  private fun disposeAllStreams() {
    hrManager.disposeHrStream()
    accManager.disposeAccStream()
    gyrManager.disposeGyrStream()
    ppgManager.disposePpgStream()
  }

  private fun sendEvent(eventName: String, params: WritableMap?) {
    reactContext
      .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java)
      .emit(eventName, params)
  }

  companion object {
    const val NAME = "PolarBridge"
    private const val TAG = "PolarBridgeModule"
    private const val API_LOGGER_TAG = "API LOGGER"
    private const val PERMISSION_REQUEST_CODE = 1
  }
}

enum class OfflineRecording {
  HR, ACC, GYRO, PPG
}
