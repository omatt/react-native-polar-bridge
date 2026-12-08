package com.polarbridge

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.WritableMap
import com.polar.sdk.api.PolarBleApi
import com.polar.sdk.api.PolarBleApi.PolarDeviceDataType
import com.polar.sdk.api.model.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch

internal class PolarSensorStreams(
  private val apiProvider: () -> PolarBleApi,
  private val send: (String, WritableMap) -> Unit
) {
  private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
  private val streams = mutableMapOf<String, Job>()

  @Synchronized
  fun start(subscriptionId: String, deviceId: String, sensor: String) {
    if (subscriptionId in streams) return
    val job = scope.launch(start = CoroutineStart.LAZY) {
      val terminal = Arguments.createMap().apply {
        putString("subscriptionId", subscriptionId)
        putBoolean("complete", true)
      }
      try {
        collect(apiProvider(), deviceId, sensor) { samples ->
          ensureActive()
          send("PolarSensorStream", Arguments.createMap().apply {
            putString("subscriptionId", subscriptionId)
            putArray("samples", Arguments.makeNativeArray(samples))
          })
        }
      } catch (cancelled: CancellationException) {
        throw cancelled
      } catch (error: Exception) {
        terminal.putString("error", error.message ?: error.javaClass.simpleName)
      }
      ensureActive()
      send("PolarSensorStream", terminal)
    }
    streams[subscriptionId] = job
    job.invokeOnCompletion {
      synchronized(this) {
        if (streams[subscriptionId] == job) streams.remove(subscriptionId)
      }
    }
    job.start()
  }

  @Synchronized
  fun stop(subscriptionId: String) {
    streams.remove(subscriptionId)?.cancel()
  }

  @Synchronized
  fun close() {
    streams.clear()
    scope.cancel()
  }

  private suspend fun collect(
    api: PolarBleApi, id: String, sensor: String, emit: (List<Map<String, Any>>) -> Unit
  ) {
    if (sensor == "HR_BROADCAST") {
      api.startListenForPolarHrBroadcasts(if (id.isEmpty()) null else setOf(id)).collect { data ->
        emit(listOf(mapOf("deviceId" to data.polarDeviceInfo.deviceId, "hr" to data.hr,
          "batteryStatus" to data.batteryStatus)))
      }
      return
    }
    val type = PolarDeviceDataType.valueOf(sensor)
    if (type == PolarDeviceDataType.PPI) {
      api.startPpiStreaming(id).collect { data ->
        emit(data.samples.map { sample ->
          mapOf("timestamp" to sample.timeStamp.toString(), "hr" to sample.hr, "ppi" to sample.ppi,
            "errorEstimate" to sample.errorEstimate, "blockerBit" to sample.blockerBit,
            "skinContactStatus" to sample.skinContactStatus, "skinContactSupported" to sample.skinContactSupported)
        })
      }
      return
    }
    val settings = api.requestStreamSettings(id, type).maxSettings()
    when (type) {
      PolarDeviceDataType.ECG -> api.startEcgStreaming(id, settings).collect { data ->
        emit(data.samples.map { sample ->
          val fields = when (sample) {
            is EcgSample -> mapOf("voltage" to sample.voltage)
            is FecgSample -> mapOf("voltage" to sample.ecg, "bioz" to sample.bioz, "status" to sample.status.toInt())
          }
          fields + ("timestamp" to sample.timeStamp.toString())
        })
      }
      PolarDeviceDataType.MAGNETOMETER -> api.startMagnetometerStreaming(id, settings).collect { data ->
        emit(data.samples.map {
          mapOf("timestamp" to it.timeStamp.toString(), "x" to it.x, "y" to it.y, "z" to it.z)
        })
      }
      PolarDeviceDataType.LOCATION -> api.startLocationStreaming(id, settings).collect { data ->
        emit(data.samples.map(::locationSample))
      }
      PolarDeviceDataType.PRESSURE -> api.startPressureStreaming(id, settings).collect { data ->
        emit(data.samples.map { mapOf("timestamp" to it.timeStamp.toString(), "pressure" to it.pressure) })
      }
      PolarDeviceDataType.TEMPERATURE,
      PolarDeviceDataType.SKIN_TEMPERATURE -> {
        val stream = if (type == PolarDeviceDataType.TEMPERATURE) api.startTemperatureStreaming(id, settings)
          else api.startSkinTemperatureStreaming(id, settings)
        stream.collect { data ->
          emit(data.samples.map { mapOf("timestamp" to it.timeStamp.toString(), "temperature" to it.temperature) })
        }
      }
      else -> error("Unsupported sensor: $sensor")
    }
  }

  private fun locationSample(sample: PolarLocationDataSample): Map<String, Any> = when (sample) {
    is GpsCoordinatesSample -> mapOf(
      "kind" to "coordinates", "timestamp" to sample.timeStamp.toString(),
      "latitude" to sample.latitude, "longitude" to sample.longitude, "time" to sample.time,
      "cumulativeDistance" to sample.cumulativeDistance, "speed" to sample.speed,
      "usedAccelerationSpeed" to sample.usedAccelerationSpeed, "coordinateSpeed" to sample.coordinateSpeed,
      "accelerationSpeedFactor" to sample.accelerationSpeedFactor, "course" to sample.course,
      "gpsChipSpeed" to sample.gpsChipSpeed, "fix" to sample.fix, "speedFlag" to sample.speedFlag,
      "fusionState" to sample.fusionState.toDouble()
    )
    is GpsSatelliteDilutionSample -> mapOf(
      "kind" to "satelliteDilution", "timestamp" to sample.timeStamp.toString(),
      "dilution" to sample.dilution, "altitude" to sample.altitude,
      "numberOfSatellites" to sample.numberOfSatellites.toDouble(), "fix" to sample.fix
    )
    is GpsSatelliteSummarySample -> mapOf(
      "kind" to "satelliteSummary", "timestamp" to sample.timeStamp.toString(),
      "seenSatelliteSummaryBand1" to satelliteSummary(sample.seenSatelliteSummaryBand1),
      "usedSatelliteSummaryBand1" to satelliteSummary(sample.usedSatelliteSummaryBand1),
      "seenSatelliteSummaryBand2" to satelliteSummary(sample.seenSatelliteSummaryBand2),
      "usedSatelliteSummaryBand2" to satelliteSummary(sample.usedSatelliteSummaryBand2),
      "maxSnr" to sample.maxSnr.toDouble()
    )
    is GpsNMEASample -> mapOf(
      "kind" to "nmea", "timestamp" to sample.timeStamp.toString(),
      "measurementPeriod" to sample.measurementPeriod.toDouble(), "statusFlags" to sample.statusFlags.toInt(),
      "nmeaMessage" to sample.nmeaMessage
    )
  }

  private fun satelliteSummary(summary: SatelliteSummary): Map<String, Int> = mapOf(
    "gpsNbrOfSat" to summary.gpsNbrOfSat.toInt(), "gpsMaxSnr" to summary.gpsMaxSnr.toInt(),
    "glonassNbrOfSat" to summary.glonassNbrOfSat.toInt(), "glonassMaxSnr" to summary.glonassMaxSnr.toInt(),
    "galileoNbrOfSat" to summary.galileoNbrOfSat.toInt(), "galileoMaxSnr" to summary.galileoMaxSnr.toInt(),
    "beidouNbrOfSat" to summary.beidouNbrOfSat.toInt(), "beidouMaxSnr" to summary.beidouMaxSnr.toInt(),
    "nbrOfSat" to summary.nbrOfSat.toInt(), "snrTop5Avg" to summary.snrTop5Avg.toInt()
  )
}
