package com.adnogpu.newclass

import android.view.MotionEvent

/** A window refresh hint lasts only while a touchscreen gesture is active. */
internal class InteractionRefresh(
    private val targetRate: () -> Float,
    private val setRate: (Float) -> Unit,
    private val postDelayed: (Runnable, Long) -> Unit,
    private val removeCallbacks: (Runnable) -> Unit,
) {
    var enabled = false
        set(value) {
            field = value
            if (!value) reset()
        }

    private var gestureRate = 0f
    private var requested = false
    private val idle = Runnable { release() }

    fun onTouch(action: Int) {
        if (!enabled) return
        when (action) {
            MotionEvent.ACTION_DOWN -> {
                reset()
                gestureRate = targetRate()
            }
            MotionEvent.ACTION_MOVE, MotionEvent.ACTION_POINTER_DOWN, MotionEvent.ACTION_POINTER_UP -> Unit
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> return reset()
            else -> return
        }
        if (gestureRate == 0f) return
        if (requested) {
            removeCallbacks(idle)
        } else {
            setRate(gestureRate)
            requested = true
        }
        // A stationary long press may never deliver another move or an up event.
        postDelayed(idle, 200L)
    }

    fun reset() {
        gestureRate = 0f
        if (requested) removeCallbacks(idle)
        release()
    }

    private fun release() {
        if (!requested) return
        requested = false
        setRate(0f)
    }

    companion object {
        fun chooseRate(rates: Sequence<Float>): Float = rates
            .filter { it.isFinite() && it > 60.5f }
            .maxOrNull() ?: 0f
    }
}
