package com.polarbridge

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

// SDK 8.5 rejects overlapping file transfers. Hold the lock until a listing finishes.
internal class PolarFileTransfers {
  private val mutex = Mutex()

  suspend fun <T> list(entries: () -> Flow<T>): List<T> = run { entries().toList() }

  suspend fun <T> run(operation: suspend () -> T): T = mutex.withLock { operation() }
}
