package pro.momin.localmind

/**
 * Where "Set as default assistant" sends the user, in order: the system
 * "Digital assistant app" page (on Pixel and Samsung this resolves to the
 * permission controller's assistant page), the default-apps list, then
 * Settings itself.
 */
object AssistantSettingsIntents {
    val ACTIONS = listOf(
        "android.settings.VOICE_INPUT_SETTINGS",
        "android.settings.MANAGE_DEFAULT_APPS_SETTINGS",
        "android.settings.SETTINGS",
    )
}
