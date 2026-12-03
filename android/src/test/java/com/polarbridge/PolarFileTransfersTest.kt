package com.polarbridge

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class PolarFileTransfersTest {
  @Test
  fun downloadWaitsUntilListingFinishes() = runTest {
    val transfers = PolarFileTransfers()
    val finishListing = CompletableDeferred<Unit>()
    var downloadStarted = false
    val entries = async {
      transfers.list {
        flow {
          emit("first")
          finishListing.await()
          emit("second")
        }
      }
    }
    runCurrent()

    val download = async {
      transfers.run { downloadStarted = true }
    }
    runCurrent()
    assertFalse(downloadStarted)

    finishListing.complete(Unit)
    assertEquals(listOf("first", "second"), entries.await())
    download.await()
    assertTrue(downloadStarted)
  }

  @Test
  fun failedTransferReleasesLockForWaitingOperation() = runTest {
    val transfers = PolarFileTransfers()
    val failTransfer = CompletableDeferred<Unit>()
    val failure = IllegalStateException("File transfer failed")
    val first = async {
      runCatching {
        transfers.run {
          failTransfer.await()
          throw failure
        }
      }
    }
    runCurrent()
    val next = async { transfers.run { "downloaded" } }
    runCurrent()
    assertFalse(next.isCompleted)

    failTransfer.complete(Unit)
    assertEquals(failure, first.await().exceptionOrNull())
    assertEquals("downloaded", next.await())
  }

  @Test
  fun cancellationReleasesLockForWaitingOperation() = runTest {
    val transfers = PolarFileTransfers()
    val first = launch { transfers.run { awaitCancellation() } }
    runCurrent()
    val next = async { transfers.run { "downloaded" } }
    runCurrent()
    assertFalse(next.isCompleted)

    first.cancelAndJoin()
    assertEquals("downloaded", next.await())
  }
}
