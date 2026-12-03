package com.polarbridge.sensors

import io.reactivex.rxjava3.processors.PublishProcessor
import io.reactivex.rxjava3.schedulers.TestScheduler
import java.util.concurrent.TimeUnit.MILLISECONDS
import org.junit.Test

class HrSampleBufferTest {
  @Test
  fun oneMillisecondBufferKeepsStreamingWhenMainThreadIsBusy() {
    val timer = TestScheduler()
    val mainThread = TestScheduler()
    val samples = PublishProcessor.create<Int>()
    val stream = samples.bufferHrSamples(1.0, 10_000L, timer)
      .observeOn(mainThread)
      .test()

    samples.onNext(72)
    timer.advanceTimeBy(300, MILLISECONDS)
    samples.onNext(73)
    timer.advanceTimeBy(300, MILLISECONDS)
    mainThread.triggerActions()

    stream.assertValues(listOf(72), listOf(73)).assertNoErrors().assertNotComplete()
    stream.cancel()
  }

  @Test
  fun zeroIntervalDeliversSamplesWithoutAdvancingTimer() {
    val timer = TestScheduler()
    val samples = PublishProcessor.create<Int>()
    val stream = samples.bufferHrSamples(0.0, 10_000L, timer).test()

    samples.onNext(72)
    samples.onNext(73)

    stream.assertValues(listOf(72), listOf(73)).assertNoErrors().assertNotComplete()
    stream.cancel()
  }

  @Test
  fun defaultIntervalBatchesSamplesAndSkipsEmptyWindows() {
    val timer = TestScheduler()
    val samples = PublishProcessor.create<Int>()
    val stream = samples.bufferHrSamples(-1.0, 10_000L, timer).test()

    samples.onNext(72)
    samples.onNext(73)
    timer.advanceTimeBy(9_999, MILLISECONDS)
    stream.assertNoValues()

    timer.advanceTimeBy(10_001, MILLISECONDS)
    stream.assertValue(listOf(72, 73)).assertNoErrors().assertNotComplete()
    stream.cancel()
  }
}
