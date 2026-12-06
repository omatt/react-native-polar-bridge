package com.polarbridge

import com.polar.androidcommunications.api.ble.exceptions.BleDisconnected
import com.polar.sdk.api.errors.PolarDeviceDisconnected
import com.polar.sdk.api.model.PolarOfflineRecordingEntry
import java.io.File
import java.io.IOException
import java.io.Writer
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.withTimeoutOrNull

internal class OfflineRecordingNotFound(path: String) :
  Exception("Offline recording was not found on the device: $path")

internal class OfflineRecordingFileError(destination: File, cause: Exception) :
  IOException("Could not save offline recording to ${destination.path}: ${cause.message}", cause)

internal fun findOfflineRecording(entries: List<PolarOfflineRecordingEntry>, path: String) =
  entries.firstOrNull { it.path == path } ?: throw OfflineRecordingNotFound(path)

internal fun isOfflineDisconnect(error: Throwable): Boolean {
  val seen = mutableSetOf<Throwable>()
  var cause: Throwable? = error
  while (cause != null && seen.add(cause)) {
    if (cause is PolarDeviceDisconnected || cause is BleDisconnected) return true
    cause = cause.cause
  }
  return false
}

internal suspend fun <T> retryOfflineTransfer(
  isReady: () -> Boolean,
  reconnectTimeoutMs: Long = 15_000,
  transfer: suspend () -> T
): T {
  try {
    return transfer()
  } catch (error: Exception) {
    if (!isOfflineDisconnect(error)) throw error
    // SDK downloads start from the beginning. Wait outside the transfer mutex.
    val reconnected = withTimeoutOrNull(reconnectTimeoutMs) {
      while (!isReady()) delay(250)
      true
    }
    if (reconnected != true) throw error
    return transfer()
  }
}

internal fun offlineRecordingDestination(filesDir: File, path: String?): File {
  if (path == null) return File(filesDir, "polar-recordings/${UUID.randomUUID()}.json")
  return File(path).also {
    require(it.isAbsolute && '\u0000' !in path) { "Destination must be an absolute file path" }
  }
}

internal fun writeOfflineFile(destination: File, write: (Writer) -> Unit) {
  val parent = destination.parentFile ?: throw IOException("Destination must have a parent directory")
  if (!parent.isDirectory && !parent.mkdirs() && !parent.isDirectory) {
    throw IOException("Could not create download directory: $parent")
  }
  val temp = File.createTempFile(".polar-", ".part", parent)
  try {
    temp.bufferedWriter().use(write)
    Files.move(temp.toPath(), destination.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
  } finally {
    Files.deleteIfExists(temp.toPath())
  }
}
