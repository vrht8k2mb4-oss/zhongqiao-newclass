package com.adnogpu.newclass

import android.view.MotionEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class InteractionRefreshTest {
    private val rates = mutableListOf<Float>()
    private var pending: Runnable? = null
    private val refresh = InteractionRefresh(
        targetRate = { 90f },
        setRate = { rates.add(it) },
        postDelayed = { task, delay ->
            assertNull(pending)
            assertEquals(200L, delay)
            pending = task
        },
        removeCallbacks = { task -> if (pending === task) pending = null },
    )

    @Test fun respectsDisplayCapabilities() {
        assertEquals(0f, InteractionRefresh.chooseRate(sequenceOf(59.94f, 60f, Float.NaN)))
        assertEquals(90f, InteractionRefresh.chooseRate(sequenceOf(90f, 60f)))
        assertEquals(120f, InteractionRefresh.chooseRate(sequenceOf(90f, 120f, 60f)))
    }

    @Test fun disabledByDefaultAndReleasesOnIdleOrFingerUp() {
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        assertEquals(emptyList<Float>(), rates)
        refresh.enabled = true
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        refresh.onTouch(MotionEvent.ACTION_MOVE)
        assertEquals(listOf(90f), rates)
        val task = checkNotNull(pending)
        pending = null
        task.run()
        refresh.onTouch(MotionEvent.ACTION_MOVE)
        refresh.onTouch(MotionEvent.ACTION_UP)
        assertEquals(listOf(90f, 0f, 90f, 0f), rates)
        assertNull(pending)
    }

    @Test fun cancelFocusLossAndDisableForgetTheGesture() {
        refresh.enabled = true
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        refresh.onTouch(MotionEvent.ACTION_CANCEL)
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        refresh.reset()
        refresh.onTouch(MotionEvent.ACTION_MOVE)
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        refresh.enabled = false
        refresh.onTouch(MotionEvent.ACTION_DOWN)
        assertEquals(listOf(90f, 0f, 90f, 0f, 90f, 0f), rates)
        assertNull(pending)
    }
}
