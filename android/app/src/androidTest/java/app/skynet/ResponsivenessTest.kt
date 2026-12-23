package app.skynet

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.assertTextContains
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.lifecycle.Lifecycle
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import java.util.concurrent.atomic.AtomicLong

class ResponsivenessTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()
    @Volatile private var phase = "start"

    private fun open(tab: String, content: String) {
        phase = "open $tab"
        val button = ui.onNode(hasText(tab) and SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab))
        button.performClick()
        button.assertIsSelected()
        ui.onNodeWithText(content).assertIsDisplayed()
    }

    @Test
    fun tabFocusInputAndResume() {
        ui.waitUntil(timeoutMillis = 30_000) {
            ui.onAllNodes(hasText("Uptime")).fetchSemanticsNodes().isNotEmpty()
        }
        // Include actual looper starvation, not just whether the process survived.
        val handler = Handler(Looper.getMainLooper())
        val worstGap = AtomicLong()
        val pulse = object : Runnable {
            var last = SystemClock.uptimeMillis()
            override fun run() {
                val now = SystemClock.uptimeMillis()
                val gap = now - last
                if (gap > 1_000) Log.w("SkynetStress", "$phase: mainGapMs=$gap")
                worstGap.set(maxOf(worstGap.get(), gap))
                last = now
                handler.postDelayed(this, 100)
            }
        }
        handler.post(pulse)
        try {
            repeat(6) { round ->
                open("Config", "Offline rule preview")
                phase = "edit preview"
                val input = ui.onNode(hasSetTextAction())
                input.performClick().assertIsFocused()
                val target = "host$round.example.invalid"
                input.performTextReplacement(target)
                input.assertTextContains(target)
                if (round % 2 == 0) {
                    phase = "stop and resume"
                    ui.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
                    ui.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
                    input.assertTextContains(target)
                }
                open("Settings", "Connection")
                phase = "focus resolver"
                ui.onNode(hasSetTextAction()).performClick().assertIsFocused()
                open("Data", "Clear")
                open("Home", "Uptime")
                Log.i("SkynetStress", "round=${round + 1} maxMainGapMs=${worstGap.get()}")
            }
        } finally {
            ui.runOnUiThread { handler.removeCallbacks(pulse) }
        }
        assertTrue("Main looper stalled for ${worstGap.get()} ms", worstGap.get() < 5_000)
    }
}
