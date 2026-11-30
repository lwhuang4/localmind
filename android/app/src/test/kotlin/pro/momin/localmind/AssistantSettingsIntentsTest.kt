package pro.momin.localmind

import org.junit.Assert.assertEquals
import org.junit.Test

class AssistantSettingsIntentsTest {
    @Test fun opensTheAssistantPageFirstThenFallsBack() {
        assertEquals(
            listOf(
                "android.settings.VOICE_INPUT_SETTINGS",
                "android.settings.MANAGE_DEFAULT_APPS_SETTINGS",
                "android.settings.SETTINGS",
            ),
            AssistantSettingsIntents.ACTIONS,
        )
    }
}
