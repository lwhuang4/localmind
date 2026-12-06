package pro.momin.localmind

import androidx.annotation.NonNull
import android.app.ActivityManager
import android.app.role.RoleManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.view.WindowInsets
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val CHANNEL = "localmind/chat_background"
    private val LOCAL_API_CHANNEL = "localmind/local_api"
    private val MEMORY_CHANNEL = "localmind/device_memory"
    private val ASSISTANT_CHANNEL = "localmind/android_assistant"
    private val GALLERY_CHANNEL = "localmind/gallery"
    private val MIC_PCM_CHANNEL = "localmind/mic_pcm"
    private val AEC3_SPEAKER_CHANNEL = "localmind/aec3_speaker"
    private var micPcm: MicPcm? = null
    private var aec3Speaker: Aec3Speaker? = null
    private val WHISPER_CHANNEL = "localmind/whisper"
    private var whisper: WhisperNative? = null

    private var assistantChannel: MethodChannel? = null
    private var pendingAssistantInvocation = false

    private val imeWatchdog = ImeInsetsWatchdog(
        schedule = { delay, action -> window.decorView.postDelayed(action, delay) },
        reapplyInsets = { window.decorView.requestApplyInsets() },
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureAssistantInvocation(intent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val decor = window.decorView
            decor.viewTreeObserver.addOnGlobalLayoutListener {
                val insets = decor.rootWindowInsets ?: return@addOnGlobalLayoutListener
                imeWatchdog.onImeVisibility(insets.isVisible(WindowInsets.Type.ime()))
            }
        }
    }

    override fun onResume() {
        super.onResume()
        imeWatchdog.reapplySoon()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) imeWatchdog.reapplySoon()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        imeWatchdog.reapplySoon()
    }

    override fun onDestroy() {
        micPcm?.stop()
        aec3Speaker?.dispose()
        whisper?.dispose()
        assistantChannel?.setMethodCallHandler(null)
        assistantChannel = null
        super.onDestroy()
    }

    // Back on the root route would otherwise finish this activity and, with
    // it, the Flutter engine while a reply may still be generating. Leave the
    // app the way Android 12+ does instead.
    override fun popSystemNavigator(): Boolean = moveTaskToBack(true)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureAssistantInvocation(intent)
        deliverAssistantInvocation()
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val appContext = applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startForeground" -> {
                    try {
                        ChatForegroundService.startService(appContext)
                        result.success(null)
                    } catch (error: IllegalStateException) {
                        // Android 12+ refuses foreground services started
                        // from the background.
                        result.error(
                            "foreground_service_unavailable",
                            error.message ?: "The background service could not start.",
                            null
                        )
                    }
                }
                "stopForeground" -> {
                    ChatForegroundService.stopService(
                        appContext,
                        ChatForegroundService.TYPE_SPECIAL_USE
                    )
                    result.success(null)
                }
                "startForegroundMic" -> {
                    try {
                        ChatForegroundService.startService(
                            appContext,
                            ChatForegroundService.TYPE_MICROPHONE
                        )
                        result.success(null)
                    } catch (error: SecurityException) {
                        result.error(
                            "microphone_permission_required",
                            error.message ?: "Microphone permission is required.",
                            null
                        )
                    } catch (error: IllegalStateException) {
                        result.error(
                            "microphone_service_unavailable",
                            error.message ?: "The microphone service could not start.",
                            null
                        )
                    }
                }
                "setNativeWorkActive" -> {
                    nativeWorkActive = call.arguments as? Boolean ?: false
                    result.success(null)
                }
                "stopForegroundMic" -> {
                    ChatForegroundService.stopService(
                        appContext,
                        ChatForegroundService.TYPE_MICROPHONE
                    )
                    result.success(null)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        val localApiChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOCAL_API_CHANNEL)
        localApiChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val text = call.argument<String>("text")
                    val stop = call.argument<String>("stop")
                    if (text == null || stop == null) {
                        result.error("invalid_notification", null, null)
                    } else {
                        ChatForegroundService.startLocalApi(appContext, localApiChannel, text, stop, result)
                    }
                }
                "stop" -> {
                    ChatForegroundService.stopService(appContext, ChatForegroundService.TYPE_LOCAL_API)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEMORY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMemoryInfo" -> {
                    val activityManager = appContext.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                    val memoryInfo = ActivityManager.MemoryInfo()
                    activityManager.getMemoryInfo(memoryInfo)
                    result.success(
                        mapOf(
                            "totalMemoryMb" to (memoryInfo.totalMem / (1024 * 1024)),
                            "availableMemoryMb" to (memoryInfo.availMem / (1024 * 1024))
                        )
                    )
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, GALLERY_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveImage" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    val mimeType = call.argument<String>("mimeType") ?: "image/png"
                    if (path == null || name == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val main = Handler(Looper.getMainLooper())
                    Thread {
                        val saved = saveToGallery(appContext, path, name, mimeType)
                        main.post { result.success(saved) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        micPcm = MicPcm(appContext).also {
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, MIC_PCM_CHANNEL).setStreamHandler(it)
        }
        whisper = WhisperNative().also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WHISPER_CHANNEL).setMethodCallHandler(it)
        }
        aec3Speaker = Aec3Speaker(appContext).also {
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AEC3_SPEAKER_CHANNEL).setMethodCallHandler(it)
            EventChannel(flutterEngine.dartExecutor.binaryMessenger, "$AEC3_SPEAKER_CHANNEL/events").setStreamHandler(it)
        }

        assistantChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ASSISTANT_CHANNEL
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumePendingInvocation" -> {
                        val wasPending = pendingAssistantInvocation
                        pendingAssistantInvocation = false
                        result.success(wasPending)
                    }
                    "getAssistantStatus" -> result.success(getAssistantStatus())
                    "requestAssistantRole" -> requestAssistantRole(result)
                    "openAssistantSettings" -> {
                        if (openAssistantSettings()) {
                            result.success(null)
                        } else {
                            result.error(
                                "assistant_settings_unavailable",
                                "Android assistant settings are unavailable.",
                                null
                            )
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        try {
            super.onActivityResult(requestCode, resultCode, data)
        } catch (error: IllegalStateException) {
            // Contain only the observed Flutter ProcessText duplicate reply.
            // Unrelated plugin errors must retain their original failure path.
            if (!ActivityResultErrors.isDuplicateProcessTextReply(error)) throw error
            Log.w("LocalMind", "ProcessText result was already delivered", error)
        }
    }

    private fun captureAssistantInvocation(intent: Intent?) {
        if (intent?.action == Intent.ACTION_ASSIST) {
            pendingAssistantInvocation = true
        }
    }

    private fun deliverAssistantInvocation() {
        if (!pendingAssistantInvocation) return
        val channel = assistantChannel ?: return

        channel.invokeMethod("assistantInvoked", null, object : MethodChannel.Result {
            override fun success(result: Any?) {
                pendingAssistantInvocation = false
            }

            override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) = Unit

            override fun notImplemented() = Unit
        })
    }

    private fun getAssistantStatus(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return "manual"

        val roleManager = getSystemService(RoleManager::class.java)
        if (!roleManager.isRoleAvailable(RoleManager.ROLE_ASSISTANT)) {
            return "unsupported"
        }
        return if (roleManager.isRoleHeld(RoleManager.ROLE_ASSISTANT)) {
            "active"
        } else {
            "available"
        }
    }

    // Android doesn't let apps request the assistant role (it isn't
    // requestable: createRequestRoleIntent comes straight back cancelled),
    // so "Set as default" opens the system page where the user picks it.
    private fun requestAssistantRole(result: MethodChannel.Result) {
        if (getAssistantStatus() == "active") {
            result.success(true)
            return
        }
        if (openAssistantSettings()) {
            result.success(false)
        } else {
            result.error(
                "assistant_settings_unavailable",
                "Android assistant settings are unavailable.",
                null
            )
        }
    }

    private fun openAssistantSettings(): Boolean {
        for (action in AssistantSettingsIntents.ACTIONS) {
            try {
                startActivity(Intent(action))
                return true
            } catch (_: ActivityNotFoundException) {
                // Try the next settings destination.
            }
        }
        return false
    }

    companion object {
        // Only touched on the main thread, like ChatForegroundService's holds.
        private var nativeWorkActive = false
    }

    // Copies a picture into Pictures/LocalMind (Android 10+, no permission).
    private fun saveToGallery(context: Context, path: String, name: String, mimeType: String): Boolean {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mimeType)
            put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/LocalMind")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values) ?: return false
        return try {
            resolver.openOutputStream(uri)?.use { out ->
                java.io.File(path).inputStream().use { it.copyTo(out) }
            } ?: throw java.io.IOException("no output stream")
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            true
        } catch (e: Exception) {
            Log.w("LocalMind", "Saving to the gallery failed", e)
            resolver.delete(uri, null, null)
            false
        }
    }
}
