package com.polarbridge

import com.polar.sdk.api.PolarBleApi.PolarDeviceDataType.HR
import com.polar.sdk.api.errors.PolarDeviceDisconnected
import com.polar.sdk.api.model.PolarHrData
import com.polar.sdk.api.model.PolarOfflineRecordingData
import com.polar.sdk.api.model.PolarOfflineRecordingEntry
import com.polar.sdk.api.model.PolarOfflineRecordingResult.Complete
import com.polar.sdk.api.model.PolarOfflineRecordingResult.Progress
import java.io.File
import java.io.IOException
import java.time.LocalDateTime
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PolarOfflineDownloadTest {
  @get:Rule val folder = TemporaryFolder()

  @Test
  fun cancelledSaveRemovesTemporaryFileAndPreservesPreviousCopy() {
    val directory = folder.newFolder()
    val destination = File(directory, "recording.json").apply { writeText("previous copy") }

    assertThrows(CancellationException::class.java) {
      writeOfflineFile(destination, beforeCommit = { throw CancellationException() }) {
        it.write("unfinished replacement")
      }
    }

    assertEquals("previous copy", destination.readText())
    assertEquals(listOf(destination.name), directory.list()?.toList())
  }

  @Test
  fun reportsIncreasingDownloadProgressAndReturnsRecording() = runTest {
    val recording = PolarOfflineRecordingData.HrOfflineRecording(
      PolarHrData(emptyList()), LocalDateTime.of(2026, 1, 1, 0, 0)
    )
    val percentages = mutableListOf<Int>()
    val updates = flowOf(
      Progress(0, 0, 0),
      Progress(0, 100, 0),
      Progress(50, 100, 50),
      Progress(50, 100, 50),
      Progress(40, 100, 40),
      Progress(100, 100, 100),
      Complete(recording)
    )

    assertSame(recording, collectOfflineDownload(updates, percentages::add))
    assertEquals(listOf(0, 50, 99), percentages)
  }

  @Test
  fun rejectsProgressWithoutCompletedRecording() = runTest {
    val result = runCatching {
      collectOfflineDownload(flowOf(Progress(50, 100, 50))) { }
    }
    assertTrue(result.exceptionOrNull() is IOException)
  }

  @Test
  fun selectsExactDevicePathAndRejectsMissingEntry() {
    val entry = PolarOfflineRecordingEntry("/U/0/HR.REC", 100, LocalDateTime.of(2026, 1, 1, 0, 0), HR)
    assertSame(entry, findOfflineRecording(listOf(entry), entry.path))
    assertThrows(OfflineRecordingNotFound::class.java) {
      findOfflineRecording(listOf(entry), "HR.REC")
    }
  }

  @Test
  fun restartsOnceWhenDeviceReconnects() = runTest {
    var ready = false
    var attempts = 0
    launch {
      delay(500)
      ready = true
    }
    val result = retryOfflineTransfer({ ready }) {
      if (++attempts == 1) throw IOException("Transfer interrupted", PolarDeviceDisconnected())
      "complete"
    }
    assertEquals("complete", result)
    assertEquals(2, attempts)
  }

  @Test
  fun propagatesDisconnectOnTimeout() = runTest {
    val disconnect = PolarDeviceDisconnected()
    val failure = runCatching { retryOfflineTransfer({ false }, 500) { throw disconnect } }
    assertSame(disconnect, failure.exceptionOrNull())
  }

  @Test
  fun doesNotRetryAgainAfterSecondDisconnect() = runTest {
    var attempts = 0
    val failure = runCatching {
      retryOfflineTransfer({ true }) {
        attempts++
        throw PolarDeviceDisconnected()
      }
    }
    assertTrue(isOfflineDisconnect(failure.exceptionOrNull()!!))
    assertEquals(2, attempts)
  }

  @Test
  fun propagatesOtherFailuresWithoutWaitingForReconnection() = runTest {
    val ioError = IOException("Storage unavailable")
    val failure = runCatching {
      retryOfflineTransfer({ error("Unexpected readiness check") }) { throw ioError }
    }
    assertSame(ioError, failure.exceptionOrNull())
  }

  @Test
  fun savesToDefaultAndExplicitDestinations() {
    val default = offlineRecordingDestination(folder.root, null)
    val explicit = File(folder.root, "custom/recording.json")
    assertEquals(File(folder.root, "polar-recordings"), default.parentFile)
    assertEquals(explicit, offlineRecordingDestination(folder.root, explicit.path))
    assertThrows(IllegalArgumentException::class.java) {
      offlineRecordingDestination(folder.root, "relative.json")
    }
    listOf(default, explicit).forEach { destination ->
      writeOfflineFile(destination) { it.write("complete") }
      assertEquals("complete", destination.readText())
      assertEquals(listOf(destination.name), destination.parentFile!!.list()!!.toList())
    }
  }

  @Test
  fun removesIncompleteFilesAndPreservesExistingDestination() {
    val destination = folder.newFile("recording.json")
    destination.writeText("previous")
    assertThrows(IOException::class.java) {
      writeOfflineFile(destination) {
        it.write("partial")
        throw IOException("Write interrupted")
      }
    }
    assertEquals("previous", destination.readText())
    assertEquals(listOf(destination.name), folder.root.list()!!.toList())
    writeOfflineFile(destination) { it.write("complete") }
    assertEquals("complete", destination.readText())
  }
}
