package com.polarbridge

import com.polar.androidcommunications.api.ble.exceptions.BleDisconnected
import com.polar.sdk.api.errors.PolarDeviceDisconnected
import com.polar.sdk.api.model.PolarOfflineRecordingData
import com.polar.sdk.api.model.PolarOfflineRecordingEntry
import com.polar.sdk.api.model.PolarOfflineRecordingResult
import java.io.File
import java.io.IOException
import java.io.Writer
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.firstOrNull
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

internal suspend fun collectOfflineDownload(
  updates: Flow<PolarOfflineRecordingResult>,
  onProgress: (Int) -> Unit
): PolarOfflineRecordingData {
  var lastPercent = -1
  val result = updates.firstOrNull { update ->
    if (update is PolarOfflineRecordingResult.Progress && update.totalBytes > 0) {
      val percent = update.progressPercent.coerceIn(0, 99)
      if (percent > lastPercent) {
        lastPercent = percent
        onProgress(percent)
      }
    }
    update is PolarOfflineRecordingResult.Complete
  } as? PolarOfflineRecordingResult.Complete
  return result?.data ?: throw IOException("Offline recording download ended before completion")
}

internal fun offlineRecordingDestination(filesDir: File, path: String?): File {
  if (path == null) return File(filesDir, "polar-recordings/${UUID.randomUUID()}.json")
  return File(path).also {
    require(it.isAbsolute && '\u0000' !in path) { "Destination must be an absolute file path" }
  }
}

internal fun writeOfflineFile(
  destination: File,
  beforeCommit: () -> Unit = {},
  write: (Writer) -> Unit
) {
  val parent = destination.parentFile ?: throw IOException("Destination must have a parent directory")
  if (!parent.isDirectory && !parent.mkdirs() && !parent.isDirectory) {
    throw IOException("Could not create download directory: $parent")
  }
  val temp = File.createTempFile(".polar-", ".part", parent)
  try {
    temp.bufferedWriter().use(write)
    beforeCommit()
    Files.move(temp.toPath(), destination.toPath(), ATOMIC_MOVE, REPLACE_EXISTING)
  } finally {
    Files.deleteIfExists(temp.toPath())
  }
}

internal class OfflineBatchFailure(
  val recordingPath: String,
  val completedPaths: List<String>,
  val failure: Exception
) : Exception(failure)

internal suspend fun <T> downloadOfflineBatch(
  directory: File,
  deviceId: String,
  isReady: () -> Boolean,
  list: suspend () -> List<PolarOfflineRecordingEntry>,
  fetch: suspend (PolarOfflineRecordingEntry) -> T,
  save: suspend (File, PolarOfflineRecordingEntry, T) -> Unit
): List<String> {
  val entries = retryOfflineTransfer(isReady, transfer = list)
  val completed = mutableListOf<String>()
  for (entry in entries.distinctBy { it.path }) {
    try {
      val recording = retryOfflineTransfer(isReady) { fetch(entry) }
      val identity = "$deviceId\u0000${entry.path}"
      val fileName = MessageDigest.getInstance("SHA-256")
        .digest(identity.toByteArray())
        .joinToString("") { "%02x".format(it) }
      val destination = File(directory, "$fileName.json")
      save(destination, entry, recording)
      completed.add(destination.absolutePath)
    } catch (error: CancellationException) {
      throw error
    } catch (error: Exception) {
      throw OfflineBatchFailure(entry.path, completed.toList(), error)
    }
  }
  return completed
}

internal fun offlineRecordingDirectory(filesDir: File, path: String?): File {
  if (path == null) return File(filesDir, "polar-recordings")
  return File(path).also {
    require(it.isAbsolute && '\u0000' !in path) { "Destination must be an absolute directory path" }
    require(!it.exists() || it.isDirectory) { "Download destination is not a directory: $path" }
  }
}
