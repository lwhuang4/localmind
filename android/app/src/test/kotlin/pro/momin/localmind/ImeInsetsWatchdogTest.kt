package pro.momin.localmind

import org.junit.Assert.assertEquals
import org.junit.Test

class ImeInsetsWatchdogTest {
    private val pending = mutableListOf<Pair<Long, () -> Unit>>()
    private var reapplied = 0
    private val watchdog = ImeInsetsWatchdog(
        schedule = { delay, action -> pending += delay to action },
        reapplyInsets = { reapplied++ },
    )

    private fun runPending() {
        val now = pending.toList()
        pending.clear()
        now.forEach { it.second() }
    }

    @Test fun keyboardClosingReappliesTheInsetsAfterTheAnimation() {
        watchdog.onImeVisibility(false)
        assertEquals(0, pending.size)
        watchdog.onImeVisibility(true)
        assertEquals(0, pending.size)
        watchdog.onImeVisibility(false)
        assertEquals(listOf(350L, 1000L), pending.map { it.first })
        runPending()
        assertEquals(2, reapplied)
    }

    @Test fun skipsTheReapplyWhenTheKeyboardOpenedAgain() {
        watchdog.onImeVisibility(true)
        watchdog.onImeVisibility(false)
        watchdog.onImeVisibility(true)
        runPending()
        assertEquals(0, reapplied)
    }

    @Test fun resumeAndFocusReapplyWhileTheKeyboardIsHidden() {
        watchdog.reapplySoon()
        runPending()
        assertEquals(2, reapplied)
    }
}
