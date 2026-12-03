package com.polarbridge.sensors

import io.reactivex.rxjava3.core.Flowable
import io.reactivex.rxjava3.core.Scheduler
import io.reactivex.rxjava3.schedulers.Schedulers
import java.util.concurrent.TimeUnit

internal fun <T : Any> Flowable<T>.bufferHrSamples(
  requestedMs: Double?,
  defaultMs: Long,
  timer: Scheduler = Schedulers.computation()
): Flowable<List<T>> {
  if (requestedMs == 0.0) return map { listOf(it) }

  val intervalMs = requestedMs
    ?.takeIf { it.isFinite() && it > 0 }
    ?.toLong()
    ?.coerceAtLeast(1L)
    ?: defaultMs

  // Empty timer ticks must not consume the main-thread delivery queue.
  return buffer(intervalMs, TimeUnit.MILLISECONDS, timer)
    .filter { it.isNotEmpty() }
}
