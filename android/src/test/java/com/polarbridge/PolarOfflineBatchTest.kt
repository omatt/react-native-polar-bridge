package com.polarbridge

import com.polar.sdk.api.PolarBleApi.PolarDeviceDataType.HR
import com.polar.sdk.api.errors.PolarDeviceDisconnected
import com.polar.sdk.api.model.PolarOfflineRecordingEntry
import java.io.File
import java.time.LocalDateTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class PolarOfflineBatchTest {
  @get:Rule val folder = TemporaryFolder()

  private val first = entry("/first/HR.REC")
  private val second = entry("/second/HR.REC")
  private val third = entry("/third/HR.REC")

  @Test
  fun downloadsDistinctRecordingsWithTheSameBasenameToTheRequestedDirectory() = runTest {
    val directory = offlineRecordingDirectory(folder.root, File(folder.root, "custom").path)
    val paths = downloadOfflineBatch(
      directory, "device", { true }, { listOf(first, second, first) }, { it.path }, ::save
    )

    assertEquals(2, paths.distinct().size)
    assertTrue(paths.all { File(it).parentFile == directory })
    assertEquals(listOf(first.path, second.path), paths.map { File(it).readText() })
    assertEquals(paths, downloadOfflineBatch(
      directory, "device", { true }, { listOf(first, second) }, { it.path }, ::save
    ))
    assertEquals(2, directory.listFiles()!!.size)
  }

  @Test
  fun retriesTheInterruptedRecordingAndContinuesWithoutFetchingCompletedRecordings() = runTest {
    val attempts = mutableListOf<String>()
    var interrupted = false
    val paths = downloadOfflineBatch(
      offlineRecordingDirectory(folder.root, null), "device", { true }, { listOf(first, second, third) },
      fetch = {
        attempts.add(it.path)
        if (it == second && !interrupted) {
          interrupted = true
          throw PolarDeviceDisconnected()
        }
        it.path
      },
      save = ::save
    )

    assertEquals(listOf(first.path, second.path, second.path, third.path), attempts)
    assertEquals(listOf(first.path, second.path, third.path), paths.map { File(it).readText() })
  }

  @Test
  fun reportsCompletedFilesWhenTheRetryAlsoDisconnects() = runTest {
    val attempts = mutableListOf<String>()
    val failure = runCatching {
      downloadOfflineBatch(
        folder.root, "device", { true }, { listOf(first, second, third) },
        fetch = {
          attempts.add(it.path)
          if (it == second) throw PolarDeviceDisconnected()
          it.path
        },
        save = ::save
      )
    }.exceptionOrNull() as OfflineBatchFailure

    assertTrue(isOfflineDisconnect(failure.failure))
    assertEquals(second.path, failure.recordingPath)
    assertEquals(listOf(first.path, second.path, second.path), attempts)
    assertEquals(first.path, File(failure.completedPaths.single()).readText())
    assertEquals(1, folder.root.listFiles()!!.size)
  }

  @Test
  fun retriesListingAfterDisconnectAndReturnsAnEmptyListWithoutWritingFiles() = runTest {
    var listings = 0
    val paths = downloadOfflineBatch(
      folder.root, "device", { true },
      list = {
        if (++listings == 1) throw PolarDeviceDisconnected()
        emptyList()
      },
      fetch = { error("No recording to fetch") },
      save = ::save
    )

    assertTrue(paths.isEmpty())
    assertEquals(2, listings)
    assertEquals(0, folder.root.listFiles()!!.size)
  }

  private fun entry(path: String) =
    PolarOfflineRecordingEntry(path, 100, LocalDateTime.of(2026, 1, 1, 0, 0), HR)

  private fun save(destination: File, entry: PolarOfflineRecordingEntry, content: String) {
    assertEquals(entry.path, content)
    writeOfflineFile(destination) { it.write(content) }
  }
}
