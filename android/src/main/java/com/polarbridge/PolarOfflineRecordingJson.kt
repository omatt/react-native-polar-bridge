package com.polarbridge

import android.util.JsonWriter
import com.polar.sdk.api.model.PolarOfflineRecordingData
import com.polar.sdk.api.model.PolarOfflineRecordingData.*
import com.polar.sdk.api.model.PolarOfflineRecordingEntry
import java.io.Writer
import java.time.ZoneOffset

internal fun writeOfflineRecording(
  writer: Writer,
  entry: PolarOfflineRecordingEntry,
  recording: PolarOfflineRecordingData
) = with(JsonWriter(writer)) {
  beginObject()
  name("path").value(entry.path)
  name("type").value(entry.type.name)
  name("startTime").value(recording.startTime.toInstant(ZoneOffset.UTC).toString())
  recording.settings?.let { settings ->
    name("settings").beginObject()
    settings.settings.forEach { (type, values) -> name(type.name).numbers(values) }
    endObject()
  }
  if (recording is PpgOfflineRecording) name("ppgType").value(recording.data.type.name)
  name("samples").beginArray()
  when (recording) {
    is AccOfflineRecording -> recording.data.samples.forEach {
      vector(it.timeStamp, it.x, it.y, it.z)
    }
    is GyroOfflineRecording -> recording.data.samples.forEach {
      vector(it.timeStamp, it.x, it.y, it.z)
    }
    is MagOfflineRecording -> recording.data.samples.forEach {
      vector(it.timeStamp, it.x, it.y, it.z)
    }
    is DerivedAccOfflineRecording -> recording.data.samples.forEach { sample ->
      sample(sample.timeStamp) {
        name("activeMethods").beginArray()
        sample.activeMethods.forEach { value(it.name) }
        endArray()
        name("methodValues").beginObject()
        sample.methodValues.forEach { (method, values) -> name(method.name).numbers(values) }
        endObject()
      }
    }
    is HrOfflineRecording -> recording.data.samples.forEach { hr ->
      beginObject()
      name("hr").value(hr.hr.toLong())
      name("correctedHr").value(hr.correctedHr.toLong())
      name("ppgQuality").value(hr.ppgQuality.toLong())
      name("rrs").numbers(hr.rrs)
      name("rrsMs").numbers(hr.rrsMs)
      name("rrAvailable").value(hr.rrAvailable)
      name("contactStatus").value(hr.contactStatus)
      name("contactStatusSupported").value(hr.contactStatusSupported)
      endObject()
    }
    is PpgOfflineRecording -> recording.data.samples.forEach {
      sample(it.timeStamp) {
        name("channelSamples").numbers(it.channelSamples)
        name("statusBits").numbers(it.statusBits)
      }
    }
    is PpiOfflineRecording -> recording.data.samples.forEach {
      sample(it.timeStamp) {
        name("ppi").value(it.ppi.toLong())
        name("errorEstimate").value(it.errorEstimate.toLong())
        name("hr").value(it.hr.toLong())
        name("blockerBit").value(it.blockerBit)
        name("skinContactStatus").value(it.skinContactStatus)
        name("skinContactSupported").value(it.skinContactSupported)
      }
    }
    is TemperatureOfflineRecording -> recording.data.samples.forEach {
      sample(it.timeStamp) { name("temperature").value(it.temperature) }
    }
    is SkinTemperatureOfflineRecording -> recording.data.samples.forEach {
      sample(it.timeStamp) { name("temperature").value(it.temperature) }
    }
  }
  endArray()
  endObject()
  flush()
}

private inline fun JsonWriter.sample(timestamp: Long, fields: JsonWriter.() -> Unit) =
  sample(timestamp.toString(), fields)

private inline fun JsonWriter.sample(timestamp: ULong, fields: JsonWriter.() -> Unit) =
  sample(timestamp.toString(), fields)

private inline fun JsonWriter.sample(timestamp: String, fields: JsonWriter.() -> Unit) {
  beginObject()
  // Keep the full SDK timestamp when the file is read by JavaScript.
  name("timeStamp").value(timestamp)
  fields()
  endObject()
}

private fun JsonWriter.vector(timestamp: Long, x: Number, y: Number, z: Number) {
  sample(timestamp) {
    name("x").value(x)
    name("y").value(y)
    name("z").value(z)
  }
}

private fun JsonWriter.numbers(values: Iterable<Int>) {
  beginArray()
  values.forEach { value(it.toLong()) }
  endArray()
}
