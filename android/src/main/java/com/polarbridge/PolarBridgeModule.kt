package com.polarbridge

import android.util.Log
import com.facebook.react.bridge.*
import com.facebook.react.module.annotations.ReactModule
import com.polar.sdk.api.PolarBleApi
import com.polar.sdk.api.PolarH10OfflineExerciseApi
import com.polar.sdk.api.PolarOfflineExerciseV2Api
import com.polar.sdk.api.PolarBleLowLevelApi
import com.polar.sdk.api.PolarDerivedMeasurementApi
import com.polar.sdk.api.PolarBleApiCallback
import com.polar.sdk.api.PolarBleDisconnectInfo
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
import com.polar.sdk.impl.utils.CaloriesType
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.last
import kotlinx.coroutines.flow.firstOrNull
import kotlinx.coroutines.flow.toList
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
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

  private val sensorStreams = PolarSensorStreams({ api }, ::sendEvent)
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
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_FEATURES_CONFIGURATION_SERVICE,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_TRAINING_DATA,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_ACTIVITY_DATA,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_FIRMWARE_UPDATE,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_FILE_TRANSFER,
        PolarBleApi.PolarBleSdkFeature.FEATURE_WATCH_FACES_CONFIGURATION,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_OFFLINE_EXERCISE_V2,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_SLEEP_DATA,
        PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_DEVICE_CONTROL,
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
        emitDeviceState(polarDeviceInfo.deviceId, "connected", polarDeviceInfo.address)
        if (!matchesConnection(polarDeviceInfo)) return
        connectedId = polarDeviceInfo.deviceId
        runResolve()
      }

      override fun deviceDisconnected(polarDeviceInfo: PolarDeviceInfo, info: PolarBleDisconnectInfo) {
        emitDeviceState(polarDeviceInfo.deviceId, "disconnected", polarDeviceInfo.address)
        if (matchesConnection(polarDeviceInfo) && !isResolved) {
          isResolved = true
          promise.reject("DEVICE_DISCONNECTED", "Polar device disconnected before the connection was ready")
        }
      }

      override fun bleSdkFeatureReady(identifier: String, feature: PolarBleApi.PolarBleSdkFeature) {
        emitDeviceState(identifier, "capabilitiesChanged")
      }

      override fun batteryChargingStatusReceived(identifier: String, chargingStatus: ChargeState) {
        emitDeviceState(identifier, "capabilitiesChanged")
      }

      private fun matchesConnection(info: PolarDeviceInfo): Boolean =
        deviceId.equals(info.deviceId, ignoreCase = true) || deviceId.equals(info.address, ignoreCase = true)

      override fun disInformationReceived(identifier: String, disInfo: DisInfo) {}

      override fun htsNotificationReceived(
        identifier: String,
        data: PolarHealthThermometerData
      ) {}

      override fun batteryLevelReceived(identifier: String, level: Int) {
        Log.d("Polar", "Battery for $identifier: $level%")
        if (identifier.equals(deviceId, ignoreCase = true) ||
            identifier.equals(connectedId, ignoreCase = true)) {
          battery = level
          runResolve()
        }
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
    sdkRequest(promise, serialized = false) {
      val chargerState = api.getChargerState(deviceId)
      Arguments.createMap().apply { putString("chargerState", chargerState.name) }
    }
  }

  private fun emitDeviceState(deviceId: String, state: String, address: String? = null) {
    sendEvent("PolarDeviceState", Arguments.createMap().apply {
      putString("deviceId", deviceId)
      putString("state", state)
      if (address != null) putString("address", address)
    })
  }

  override fun enableSdkMode(deviceId: String) {
    Log.e(TAG, "Enable SDK Mode device: $deviceId ")
    try {
      // Dispose all existing streams. SDK mode enable command stops all the streams
      // but client is not informed. This is workaround for the bug.
      disposeAllStreams()
      rxCompletable { api.enableSDKMode(deviceId) }
        .subscribe(
          { emitDeviceState(deviceId, "capabilitiesChanged") },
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
          { emitDeviceState(deviceId, "capabilitiesChanged") },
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

  override fun getOfflineRecordingStatus(deviceId: String, promise: Promise) {
    rxSingle {
      val activeTypes = fileTransfers.run { api.getOfflineRecordingStatus(deviceId) }
      Arguments.createArray().apply {
        activeTypes.map { it.name }.sorted().forEach { pushString(it) }
      }
    }.subscribe(
      { promise.resolve(it) },
      { rejectOfflineTransfer(promise, "OFFLINE_RECORDING_STATUS_ERROR", it) }
    )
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

  private val downloadScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
  private val activeDownloads = ConcurrentHashMap<Pair<String, String>, Job>()

  override fun cancelOfflineRecordingDownload(deviceId: String, recordingPath: String) {
    activeDownloads[deviceId to recordingPath]?.cancel()
  }

  override fun downloadOfflineRecording(
    deviceId: String,
    recordingPath: String,
    destinationPath: String?,
    promise: Promise
  ) {
    val key = deviceId to recordingPath
    var savedPath: String? = null
    val job = downloadScope.launch(start = CoroutineStart.LAZY) {
      require(recordingPath.isNotBlank()) { "A recording path is required" }
      val destination = offlineRecordingDestination(reactContext.filesDir, destinationPath)
      fun emitProgress(stage: String, percent: Int? = null) {
        sendEvent("PolarOfflineDownloadProgress", Arguments.createMap().apply {
          putString("deviceId", deviceId)
          putString("recordingPath", recordingPath)
          putString("stage", stage)
          if (percent != null) putInt("percent", percent)
        })
      }

      val (entry, recording) = retryOfflineTransfer({ offlineRecordingReady(deviceId) }) {
        emitProgress("downloading")
        val entry = findOfflineRecording(listOfflineRecordings(deviceId), recordingPath)
        val recording = fileTransfers.run {
          collectOfflineDownload(api.getOfflineRecordWithProgress(deviceId, entry, recordingKey)) { percent ->
            emitProgress("downloading", percent)
          }
        }
        entry to recording
      }
      emitProgress("saving")
      saveOfflineRecording(destination, entry, recording)
      savedPath = destination.absolutePath
    }
    if (activeDownloads.putIfAbsent(key, job) != null) {
      job.cancel()
      promise.reject("DOWNLOAD_IN_PROGRESS", "This recording is already downloading")
      return
    }
    job.invokeOnCompletion { error ->
      activeDownloads.remove(key, job)
      when (error) {
        null -> promise.resolve(savedPath)
        is CancellationException -> promise.reject("DOWNLOAD_CANCELLED", "Offline recording download cancelled", error)
        else -> rejectOfflineTransfer(promise, "DOWNLOAD_RECORDING_ERROR", error)
      }
    }
    job.start()
  }

  private fun offlineRecordingReady(deviceId: String): Boolean =
    api.isFeatureReady(deviceId, PolarBleApi.PolarBleSdkFeature.FEATURE_POLAR_OFFLINE_RECORDING)

  private suspend fun readOfflineRecording(deviceId: String, entry: PolarOfflineRecordingEntry) =
    fileTransfers.run { api.getOfflineRecord(deviceId, entry, recordingKey) }

  private suspend fun saveOfflineRecording(
    destination: File,
    entry: PolarOfflineRecordingEntry,
    recording: PolarOfflineRecordingData
  ) = withContext(Dispatchers.IO) {
    try {
      writeOfflineFile(destination, beforeCommit = { coroutineContext.ensureActive() }) { writer ->
        writeOfflineRecording(writer, entry, recording)
      }
    } catch (error: IOException) {
      throw OfflineRecordingFileError(destination, error)
    } catch (error: SecurityException) {
      throw OfflineRecordingFileError(destination, error)
    }
  }

  private fun rejectOfflineTransfer(promise: Promise, fallbackCode: String, error: Throwable) {
    val batch = error as? OfflineBatchFailure
    val failure = batch?.failure ?: error
    val code = when {
      isOfflineDisconnect(failure) -> "DEVICE_DISCONNECTED"
      failure is OfflineRecordingNotFound -> "RECORDING_NOT_FOUND"
      failure is PolarInvalidArgument || failure is IllegalArgumentException -> "INVALID_ARGUMENT"
      failure is OfflineRecordingFileError -> "DOWNLOAD_FILE_ERROR"
      else -> fallbackCode
    }
    val message = if (code == "DEVICE_DISCONNECTED") {
      "Polar device disconnected. Reconnect and retry the offline recording operation."
    } else {
      failure.message ?: "Offline recording operation failed"
    }
    if (batch == null) {
      promise.reject(code, message, failure)
    } else {
      val details = Arguments.createMap().apply {
        putString("recordingPath", batch.recordingPath)
        putArray("completedPaths", Arguments.fromList(batch.completedPaths))
      }
      promise.reject(code, message, failure, details)
    }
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

  override fun downloadAllOfflineRecordings(
    deviceId: String,
    destinationPath: String?,
    promise: Promise
  ) {
    rxSingle {
      val directory = offlineRecordingDirectory(reactContext.filesDir, destinationPath)
      val paths = downloadOfflineBatch(
        directory = directory,
        deviceId = deviceId,
        isReady = { offlineRecordingReady(deviceId) },
        list = { listOfflineRecordings(deviceId) },
        fetch = { entry -> readOfflineRecording(deviceId, entry) },
        save = ::saveOfflineRecording
      )
      Arguments.fromList(paths)
    }.subscribe(
      { promise.resolve(it) },
      { rejectOfflineTransfer(promise, "DOWNLOAD_RECORDING_ERROR", it) }
    )
  }

  override fun deleteOfflineRecording(deviceId: String, recordingPath: String, promise: Promise) {
    rxCompletable {
      require(recordingPath.isNotBlank()) { "A recording path is required" }
      fileTransfers.run {
        val entries = api.listOfflineRecordings(deviceId).toList()
        val entry = findOfflineRecording(entries, recordingPath)
        api.removeOfflineRecord(deviceId, entry)
      }
    }.subscribe(
      { promise.resolve(null) },
      { rejectOfflineTransfer(promise, "DELETE_RECORDING_ERROR", it) }
    )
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
            sendEvent("onScanComplete", Arguments.createMap())
          }
        )
    } else {
      scanDisposable?.dispose()
      sendEvent("onScanComplete", Arguments.createMap())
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

  private fun sdkRequest(promise: Promise, serialized: Boolean = true, operation: suspend () -> Any?) {
    rxSingle { (if (serialized) fileTransfers.run { operation() } else operation()) ?: Unit }.subscribe(
      { promise.resolve(if (it === Unit) null else it) },
      { promise.reject("POLAR_SDK_ERROR", it.message, it) }
    )
  }

  override fun isSdkModeEnabled(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.isSDKModeEnabled(deviceId)
    }

  override fun isFtuDone(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.isFtuDone(deviceId)
    }

  override fun getMultiBLEConnectionMode(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.getMultiBLEConnectionMode(deviceId)
    }

  override fun getSensorInitiatedSecurityMode(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.getSensorInitiatedSecurityMode(deviceId)
    }

  override fun isOfflineExerciseV2Supported(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarOfflineExerciseV2Api).isOfflineExerciseV2Supported(deviceId)
    }

  override fun getOfflineExerciseStatusV2(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarOfflineExerciseV2Api).getOfflineExerciseStatusV2(deviceId)
    }

  override fun getSleepRecordingState(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.getSleepRecordingState(deviceId)
    }

  override fun getRssiValue(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.getRSSIValue(deviceId)
    }

  override fun checkIfDeviceDisconnectedDueRemovedPairing(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.checkIfDeviceDisconnectedDueRemovedPairing(deviceId).first
    }

  override fun setMultiBLEConnectionMode(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setMultiBLEConnectionMode(deviceId, enabled)
      null
    }

  override fun setSensorInitiatedSecurityMode(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setSensorInitiatedSecurityMode(deviceId, enabled)
      null
    }

  override fun setUsbConnectionMode(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setUsbConnectionMode(deviceId, enabled)
      null
    }

  override fun setAutomaticOHRMeasurementEnabled(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setAutomaticOHRMeasurementEnabled(deviceId, enabled)
      null
    }

  override fun doRestart(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.doRestart(deviceId)
      null
    }

  override fun setWarehouseSleep(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.setWarehouseSleep(deviceId)
      null
    }

  override fun setHibernateMode(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.setHibernateMode(deviceId)
      null
    }

  override fun turnDeviceOff(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.turnDeviceOff(deviceId)
      null
    }

  override fun setDaylightSavingTime(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.setDaylightSavingTime(deviceId)
      null
    }

  override fun waitForConnection(deviceId: String, promise: Promise) =
    sdkRequest(promise, serialized = false) {
      api.waitForConnection(deviceId)
      null
    }

  override fun pauseExercise(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.pauseExercise(deviceId)
      null
    }

  override fun resumeExercise(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.resumeExercise(deviceId)
      null
    }

  override fun stopSleepRecording(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.stopSleepRecording(deviceId)
      null
    }

  override fun stopOfflineExerciseV2(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarOfflineExerciseV2Api).stopOfflineExerciseV2(deviceId)
      null
    }

  override fun startExercise(deviceId: String, sportId: String, promise: Promise) =
    sdkRequest(promise) {
      val id = sportId.toLongOrNull()
      require(id != null && id > 0) { "sportId must be a positive signed 64-bit integer" }
      api.startExercise(deviceId, id)
      null
    }

  override fun stopExercise(deviceId: String, save: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.stopExercise(deviceId, save)
      null
    }

  override fun getExerciseStatus(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      val status = api.getExerciseStatus(deviceId)
      Arguments.createMap().apply {
        putString("status", status.status.name)
        putString("sportId", status.sportId.toString())
      }
    }

  override fun getAvailableOnlineStreamDataTypes(deviceId: String, promise: Promise) =
    sdkRequest(promise, serialized = false) {
      Arguments.fromList(api.getAvailableOnlineStreamDataTypes(deviceId).map { it.name }.sorted())
    }

  override fun getAvailableOfflineRecordingDataTypes(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      Arguments.fromList(api.getAvailableOfflineRecordingDataTypes(deviceId).map { it.name }.sorted())
    }

  override fun getAvailableHRServiceDataTypes(deviceId: String, promise: Promise) =
    sdkRequest(promise, serialized = false) {
      Arguments.fromList(api.getAvailableHRServiceDataTypes(deviceId).map { it.name }.sorted())
    }

  override fun requestStreamSettings(deviceId: String, feature: String, promise: Promise) =
    sdkRequest(promise) {
      val type = PolarBleApi.PolarDeviceDataType.valueOf(feature)
      val settings = api.requestStreamSettings(deviceId, type).settings
      Arguments.createArray().apply {
        settings.toSortedMap(compareBy { it.numVal }).forEach { (setting, values) ->
          pushMap(Arguments.createMap().apply {
            putInt("id", setting.numVal)
            putArray("values", Arguments.fromList(values.sorted()))
          })
        }
      }
    }

  override fun requestFullStreamSettings(deviceId: String, feature: String, promise: Promise) =
    sdkRequest(promise) {
      val type = PolarBleApi.PolarDeviceDataType.valueOf(feature)
      val settings = api.requestFullStreamSettings(deviceId, type).settings
      Arguments.createArray().apply {
        settings.toSortedMap(compareBy { it.numVal }).forEach { (setting, values) ->
          pushMap(Arguments.createMap().apply {
            putInt("id", setting.numVal)
            putArray("values", Arguments.fromList(values.sorted()))
          })
        }
      }
    }

  override fun requestOfflineRecordingSettings(deviceId: String, feature: String, promise: Promise) =
    sdkRequest(promise) {
      val type = PolarBleApi.PolarDeviceDataType.valueOf(feature)
      val settings = api.requestOfflineRecordingSettings(deviceId, type).settings
      Arguments.createArray().apply {
        settings.toSortedMap(compareBy { it.numVal }).forEach { (setting, values) ->
          pushMap(Arguments.createMap().apply {
            putInt("id", setting.numVal)
            putArray("values", Arguments.fromList(values.sorted()))
          })
        }
      }
    }

  override fun requestFullOfflineRecordingSettings(deviceId: String, feature: String, promise: Promise) =
    sdkRequest(promise) {
      val type = PolarBleApi.PolarDeviceDataType.valueOf(feature)
      val settings = api.requestFullOfflineRecordingSettings(deviceId, type).settings
      Arguments.createArray().apply {
        settings.toSortedMap(compareBy { it.numVal }).forEach { (setting, values) ->
          pushMap(Arguments.createMap().apply {
            putInt("id", setting.numVal)
            putArray("values", Arguments.fromList(values.sorted()))
          })
        }
      }
    }

  override fun isFeatureReady(deviceId: String, feature: String, promise: Promise) =
    sdkRequest(promise) {
      api.isFeatureReady(deviceId, PolarBleApi.PolarBleSdkFeature.valueOf(feature))
    }

  override fun setAutomaticReconnection(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setAutomaticReconnection(enabled)
      null
    }

  override fun setPolarFilter(deviceId: String, enabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setPolarFilter(enabled)
      null
    }

  override fun setUserDeviceLocation(deviceId: String, location: Double, promise: Promise) =
    sdkRequest(promise) {
      require(location in 0.0..255.0 && location % 1.0 == 0.0) { "Invalid sensor location" }
      api.setUserDeviceLocation(deviceId, location.toInt())
      null
    }

  override fun startH10Recording(deviceId: String, exerciseId: String, intervalSeconds: Double, sampleType: String, promise: Promise) =
    sdkRequest(promise) {
      require(exerciseId.length in 1..64) { "Exercise ID must contain 1 to 64 characters" }
      val interval = PolarH10OfflineExerciseApi.RecordingInterval.entries.firstOrNull { it.value.toDouble() == intervalSeconds }
      requireNotNull(interval) { "Recording interval must be 1 or 5 seconds" }
      api.startRecording(deviceId, exerciseId, interval, PolarH10OfflineExerciseApi.SampleType.valueOf(sampleType))
      null
    }

  override fun stopH10Recording(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.stopRecording(deviceId)
      null
    }

  override fun getH10RecordingStatus(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      val status = api.requestRecordingStatus(deviceId)
      Arguments.createMap().apply {
        putBoolean("ongoing", status.ongoing)
        putString("entryId", status.entryId)
        putBoolean("supported", status.supported)
      }
    }

  override fun listH10Exercises(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      Arguments.createArray().apply {
        api.listExercises(deviceId).toList().forEach { entry ->
          pushMap(Arguments.createMap().apply {
            putString("path", entry.path)
            putString("entryId", entry.identifier)
            putDouble("date", entry.date.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli().toDouble())
          })
        }
      }
    }

  override fun fetchH10Exercise(deviceId: String, path: String, promise: Promise) =
    sdkRequest(promise) {
      val entry = api.listExercises(deviceId).firstOrNull { it.path == path }
      requireNotNull(entry) { "Exercise path was not found" }
      val exercise = api.fetchExercise(deviceId, entry)
      Arguments.createMap().apply {
        putInt("interval", exercise.recordingInterval)
        putArray("samples", Arguments.fromList(exercise.hrSamples))
      }
    }

  override fun removeH10Exercise(deviceId: String, path: String, promise: Promise) =
    sdkRequest(promise) {
      val entry = api.listExercises(deviceId).firstOrNull { it.path == path }
      requireNotNull(entry) { "Exercise path was not found" }
      api.removeExercise(deviceId, entry)
      null
    }

  override fun listOfflineExercisesV2(deviceId: String, directoryPath: String, promise: Promise) =
    sdkRequest(promise) {
      Arguments.createArray().apply {
        (api as PolarOfflineExerciseV2Api).listOfflineExercisesV2(deviceId, directoryPath).toList().forEach { entry ->
          pushMap(Arguments.createMap().apply {
            putString("path", entry.path)
            putString("entryId", entry.identifier)
            putDouble("date", entry.date.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli().toDouble())
          })
        }
      }
    }

  override fun fetchOfflineExerciseV2(deviceId: String, path: String, directoryPath: String, promise: Promise) =
    sdkRequest(promise) {
      val entry = (api as PolarOfflineExerciseV2Api).listOfflineExercisesV2(deviceId, directoryPath).firstOrNull { it.path == path }
      requireNotNull(entry) { "Exercise path was not found" }
      val exercise = (api as PolarOfflineExerciseV2Api).fetchOfflineExerciseV2(deviceId, entry)
      Arguments.createMap().apply {
        putInt("interval", exercise.recordingInterval)
        putArray("samples", Arguments.fromList(exercise.hrSamples))
      }
    }

  override fun removeOfflineExerciseV2(deviceId: String, path: String, directoryPath: String, promise: Promise) =
    sdkRequest(promise) {
      val entry = (api as PolarOfflineExerciseV2Api).listOfflineExercisesV2(deviceId, directoryPath).firstOrNull { it.path == path }
      requireNotNull(entry) { "Exercise path was not found" }
      (api as PolarOfflineExerciseV2Api).removeOfflineExerciseV2(deviceId, entry)
      null
    }

  override fun startOfflineExerciseV2(deviceId: String, sportId: Double, promise: Promise) =
    sdkRequest(promise) {
      val profile = PolarExerciseSession.SportProfile.entries.firstOrNull { it.id.toDouble() == sportId }
      requireNotNull(profile) { "Unsupported offline exercise sport profile" }
      val start = (api as PolarOfflineExerciseV2Api).startOfflineExerciseV2(deviceId, profile)
      Arguments.createMap().apply {
        putString("result", start.result.name.replace("_", "").lowercase())
        putString("directoryPath", start.directoryPath)
      }
    }

  private fun parseCalendarDay(value: String): LocalDate {
    val day = LocalDate.parse(value)
    require(day.year in 1..9999 && day.toString() == value) { "Expected a date in YYYY-MM-DD format" }
    return day
  }

  override fun getSleepRecordingStatus(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      api.getSleepRecordingStatus(deviceId).name
    }

  override fun getSteps(deviceId: String, fromDate: String, toDate: String, promise: Promise) =
    sdkRequest(promise) {
      val from = parseCalendarDay(fromDate)
      val to = parseCalendarDay(toDate)
      require(from <= to) { "fromDate must precede or equal toDate" }
      Arguments.makeNativeArray(api.getSteps(deviceId, from, to).mapNotNull { record ->
        val date = record.date ?: return@mapNotNull null
        val value = record.steps ?: return@mapNotNull null
        mapOf("date" to date.toString(), "steps" to value)
      })
    }

  override fun getDistance(deviceId: String, fromDate: String, toDate: String, promise: Promise) =
    sdkRequest(promise) {
      val from = parseCalendarDay(fromDate)
      val to = parseCalendarDay(toDate)
      require(from <= to) { "fromDate must precede or equal toDate" }
      Arguments.makeNativeArray(api.getDistance(deviceId, from, to).map { record ->
        mapOf("date" to record.date.toString(), "distanceMeters" to record.distanceMeters)
      })
    }

  override fun getCalories(deviceId: String, fromDate: String, toDate: String, caloriesType: String, promise: Promise) =
    sdkRequest(promise) {
      val from = parseCalendarDay(fromDate)
      val to = parseCalendarDay(toDate)
      require(from <= to) { "fromDate must precede or equal toDate" }
      Arguments.makeNativeArray(api.getCalories(deviceId, from, to, CaloriesType.valueOf(caloriesType)).mapNotNull { record ->
        val date = record.date ?: return@mapNotNull null
        val value = record.calories ?: return@mapNotNull null
        mapOf("date" to date.toString(), "calories" to value)
      })
    }

  override fun getOfflineRecordingTriggerSetup(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      val trigger = api.getOfflineRecordingTriggerSetup(deviceId)
      Arguments.makeNativeMap(mapOf(
        "mode" to trigger.triggerMode.name,
        "features" to trigger.triggerFeatures.entries.sortedBy { it.key.name }.map { (feature, settings) ->
          mapOf("type" to feature.name, "settings" to settings?.settings.orEmpty().entries.sortedBy { it.key.numVal }
            .map { (key, values) -> mapOf("id" to key.numVal, "values" to values.sorted()) })
        }
      ))
    }

  override fun checkFirmwareUpdate(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      val result = api.checkFirmwareUpdate(deviceId).first()
      Arguments.makeNativeMap(when (result) {
        is CheckFirmwareUpdateStatus.CheckFwUpdateAvailable -> mapOf(
          "status" to "AVAILABLE", "version" to result.version, "mandatory" to result.mandatoryUpdate, "details" to "")
        is CheckFirmwareUpdateStatus.CheckFwUpdateNotAvailable -> mapOf(
          "status" to "UNAVAILABLE", "version" to "", "mandatory" to false, "details" to result.details)
        is CheckFirmwareUpdateStatus.CheckFwUpdateFailed -> mapOf(
          "status" to "FAILED", "version" to "", "mandatory" to false, "details" to result.details)
      })
    }

  override fun updateFirmware(deviceId: String, firmwareUrl: String, promise: Promise) =
    sdkRequest(promise) {
      val stream = if (firmwareUrl.isEmpty()) api.updateFirmware(deviceId) else api.updateFirmware(deviceId, firmwareUrl)
      val result = stream.last()
      val status = when (result) {
        is FirmwareUpdateStatus.FwUpdateCompletedSuccessfully -> "COMPLETED"
        is FirmwareUpdateStatus.FwUpdateNotAvailable -> "UNAVAILABLE"
        is FirmwareUpdateStatus.FwUpdateFailed -> "FAILED"
        else -> error("Firmware update ended before a result was received")
      }
      Arguments.makeNativeMap(mapOf("status" to status, "details" to result.details))
    }

  override fun listSplitOfflineRecordings(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      val entries = api.listSplitOfflineRecordings(deviceId).toList()
      Arguments.makeNativeArray(entries.map { entry ->
        mapOf("recTimestamp" to entry.date.toInstant(ZoneOffset.UTC).toEpochMilli().toDouble(),
          "path" to entry.path, "size" to entry.size.toDouble())
      })
    }

  override fun downloadSplitOfflineRecording(deviceId: String, path: String, destinationPath: String, promise: Promise) =
    sdkRequest(promise) {
      require(path.isNotBlank()) { "A recording path is required" }
      val entry = findOfflineRecording(api.listSplitOfflineRecordings(deviceId).toList(), path)
      val recording = api.getSplitOfflineRecord(deviceId, entry, recordingKey)
      val destination = offlineRecordingDestination(reactContext.filesDir, destinationPath.ifEmpty { null })
      saveOfflineRecording(destination, entry, recording)
      destination.absolutePath
    }

  override fun getNightlyRecharge(deviceId: String, fromDate: String, toDate: String, promise: Promise) =
    sdkRequest(promise) {
      val from = parseCalendarDay(fromDate)
      val to = parseCalendarDay(toDate)
      require(from <= to) { "fromDate must precede or equal toDate" }
      val zone = ZoneId.systemDefault()
      Arguments.makeNativeArray(api.getNightlyRecharge(deviceId, from, to).map { record ->
        mapOf(
          "createdTimestamp" to record.createdTimestamp.atZone(zone).toInstant().toEpochMilli().toDouble(),
          "modifiedTimestamp" to record.modifiedTimestamp?.atZone(zone)?.toInstant()?.toEpochMilli()?.toDouble(),
          "sleepResultDate" to record.sleepResultDate?.toString(),
          "ansStatus" to record.ansStatus,
          "recoveryIndicator" to record.recoveryIndicator,
          "recoveryIndicatorSubLevel" to record.recoveryIndicatorSubLevel,
          "ansRate" to record.ansRate,
          "scoreRateObsolete" to record.scoreRateObsolete,
          "meanNightlyRecoveryRRI" to record.meanNightlyRecoveryRRI,
          "meanNightlyRecoveryRMSSD" to record.meanNightlyRecoveryRMSSD,
          "meanNightlyRecoveryRespirationInterval" to record.meanNightlyRecoveryRespirationInterval,
          "meanBaselineRRI" to record.meanBaselineRRI,
          "sdBaselineRRI" to record.sdBaselineRRI,
          "meanBaselineRMSSD" to record.meanBaselineRMSSD,
          "sdBaselineRMSSD" to record.sdBaselineRMSSD,
          "meanBaselineRespirationInterval" to record.meanBaselineRespirationInterval,
          "sdBaselineRespirationInterval" to record.sdBaselineRespirationInterval,
          "sleepTip" to record.sleepTip,
          "vitalityTip" to record.vitalityTip,
          "exerciseTip" to record.exerciseTip
        ).filterValues { it != null }
      })
    }

  private fun exactNonnegativeInt(value: Double): Int {
    val result = value.toInt()
    require(result >= 0 && result.toDouble() == value) { "Expected a nonnegative 32-bit integer" }
    return result
  }

  override fun setLedConfig(deviceId: String, sdkModeLedEnabled: Boolean, ppiModeLedEnabled: Boolean, promise: Promise) =
    sdkRequest(promise) {
      api.setLedConfig(deviceId, LedConfig(sdkModeLedEnabled, ppiModeLedEnabled))
      null
    }

  override fun getWatchFaceConfig(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      Arguments.fromList(api.getWatchFaceConfig(deviceId).enabledComplications.map { it.complicationId })
    }

  override fun setWatchFaceConfig(deviceId: String, complicationIds: ReadableArray, promise: Promise) =
    sdkRequest(promise) {
      val complications = (0 until complicationIds.size()).map { index ->
        val value = complicationIds.getString(index)
        requireNotNull(PolarWatchFaceComplication.entries.firstOrNull { it.complicationId == value }) {
          "Unknown watch-face complication: $value"
        }
      }
      api.setWatchFaceConfig(deviceId, PolarWatchFaceConfig(complications))
      null
    }

  override fun exportDeviceLogs(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      Arguments.makeNativeArray(api.exportDeviceLogs(deviceId).map { log ->
        mapOf("path" to log.path, "dataBase64" to android.util.Base64.encodeToString(log.data, android.util.Base64.NO_WRAP))
      })
    }

  override fun requestDerivedMeasurementGroupIds(deviceId: String, sourceType: String, promise: Promise) =
    sdkRequest(promise) {
      val type = PolarBleApi.PolarDeviceDataType.valueOf(sourceType)
      Arguments.fromList((api as PolarDerivedMeasurementApi).requestDerivedMeasurementGroupIds(deviceId, type).sorted())
    }

  override fun requestDerivedMeasurementSettingsGroup(deviceId: String, groupId: Double, promise: Promise) =
    sdkRequest(promise) {
      val group = (api as PolarDerivedMeasurementApi).requestDerivedMeasurementSettingsGroup(
        deviceId, exactNonnegativeInt(groupId)
      )
      Arguments.makeNativeMap(mapOf(
        "groupId" to group.groupId,
        "sourceTypes" to group.sourceTypes.map { it.name }.sorted(),
        "sourceSampleRates" to group.sourceSampleRates.sorted(),
        "timeWindowOptions" to group.timeWindowOptions.sorted(),
        "supportedMethods" to group.supportedMethods.map { it.id }.sorted()
      ))
    }

  override fun startDerivedOfflineRecording(deviceId: String, groupId: Double, sourceType: String, sampleRate: Double, timeWindowMs: Double, selectedMethods: ReadableArray, promise: Promise) =
    sdkRequest(promise) {
      val methods = (0 until selectedMethods.size()).map { index ->
        val value = exactNonnegativeInt(selectedMethods.getDouble(index))
        requireNotNull(PolarDerivedMeasurementMethod.entries.firstOrNull { it.id == value }) {
          "Unknown derived measurement method: $value"
        }
      }.toSet()
      val settings = PolarDerivedMeasurementSettings(
        exactNonnegativeInt(groupId), PolarBleApi.PolarDeviceDataType.valueOf(sourceType),
        exactNonnegativeInt(sampleRate), exactNonnegativeInt(timeWindowMs), methods
      )
      (api as PolarDerivedMeasurementApi).startDerivedOfflineRecording(deviceId, settings, recordingKey)
      null
    }

  override fun stopDerivedOfflineRecording(deviceId: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarDerivedMeasurementApi).stopDerivedOfflineRecording(deviceId)
      null
    }

  override fun getFileList(deviceId: String, directoryPath: String, recurseDeep: Boolean, promise: Promise) =
    sdkRequest(promise) {
      Arguments.fromList((api as PolarBleLowLevelApi).getFileList(deviceId, directoryPath, recurseDeep))
    }

  override fun readDeviceFile(deviceId: String, path: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarBleLowLevelApi).readFile(deviceId, path)?.let { data ->
        android.util.Base64.encodeToString(data, android.util.Base64.NO_WRAP)
      }
    }

  override fun writeDeviceFile(deviceId: String, path: String, dataBase64: String, promise: Promise) =
    sdkRequest(promise) {
      val data = android.util.Base64.decode(dataBase64, android.util.Base64.DEFAULT)
      (api as PolarBleLowLevelApi).writeFile(deviceId, path, data)
      null
    }

  override fun deleteDeviceFileOrDirectory(deviceId: String, path: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarBleLowLevelApi).deleteFileOrDirectory(deviceId, path)
      null
    }

  override fun createDeviceFolder(deviceId: String, path: String, promise: Promise) =
    sdkRequest(promise) {
      (api as PolarBleLowLevelApi).createFolder(deviceId, path)
      null
    }

  override fun startSensorStream(subscriptionId: String, deviceId: String, sensor: String) {
    sensorStreams.start(subscriptionId, deviceId, sensor)
  }

  override fun stopSensorStream(subscriptionId: String) {
    sensorStreams.stop(subscriptionId)
  }

  override fun invalidate() {
    sensorStreams.close()
    downloadScope.cancel()
    super.invalidate()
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
