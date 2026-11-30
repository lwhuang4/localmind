package pro.momin.localmind

/**
 * Flutter defers window insets while the keyboard animates and replays the
 * last ones it saved when the animation ends. When the keyboard is hidden by
 * the back gesture or the app goes to the background mid-animation, the
 * replayed insets can still be the "keyboard shown" ones, so the chat stays
 * squeezed above an empty band. This asks Android to send the real insets
 * again after the keyboard closes, once the animation has finished.
 */
class ImeInsetsWatchdog(
    private val schedule: (delayMs: Long, action: () -> Unit) -> Unit,
    private val reapplyInsets: () -> Unit,
) {
    private var imeVisible = false

    /** Call on every layout pass with whether the keyboard is showing. */
    fun onImeVisibility(visible: Boolean) {
        val closed = imeVisible && !visible
        imeVisible = visible
        if (closed) reapplySoon()
    }

    /** After resume, focus or rotation: the insets may be stale too. */
    fun reapplySoon() {
        for (delay in REAPPLY_DELAYS_MS) {
            schedule(delay) { if (!imeVisible) reapplyInsets() }
        }
    }

    companion object {
        /** After the IME animation (about 250 ms), and once more later. */
        val REAPPLY_DELAYS_MS = longArrayOf(350L, 1000L)
    }
}
