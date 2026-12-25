package dev.jfcofer.diapason.core_platform

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioManager
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

/**
 * The Android side of `core_platform`: the audio capabilities and the keep-awake channels
 * (docs/adr/0024).
 *
 * It only reports what the platform says and does what it is told. Choosing an input preset from
 * the answers is policy and lives in Rust (`diapason_session::choose_input_preset`); when the
 * screen stays on is the tuner's.
 */
class CorePlatformPlugin : FlutterPlugin, ActivityAware {
    private val screen = Screen()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        AudioCapabilitiesApi.setUp(
            binding.binaryMessenger,
            AudioCapabilities(binding.applicationContext),
        )
        KeepAwakeApi.setUp(binding.binaryMessenger, screen)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        AudioCapabilitiesApi.setUp(binding.binaryMessenger, null)
        KeepAwakeApi.setUp(binding.binaryMessenger, null)
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) =
        screen.follow(binding.activity)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) =
        screen.follow(binding.activity)

    override fun onDetachedFromActivityForConfigChanges() = screen.follow(null)

    override fun onDetachedFromActivity() = screen.follow(null)
}

/** Keeps the activity's window awake while asked, through an activity recreated meanwhile. */
private class Screen : KeepAwakeApi {
    private var activity: Activity? = null
    private var awake = false

    fun follow(next: Activity?) {
        activity = next
        if (awake) keepOn()
    }

    override fun keepOn() {
        awake = true
        activity?.window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun release() {
        awake = false
        activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }
}

/** Reads the device's audio properties. Each answer is null when the platform gives none. */
private class AudioCapabilities(private val context: Context) : AudioCapabilitiesApi {
    override fun read(): AudioCapabilitiesMessage {
        val audio = context.getSystemService(AudioManager::class.java)
        val packages = context.packageManager
        return AudioCapabilitiesMessage(
            unprocessedSource =
                audio
                    ?.getProperty(AudioManager.PROPERTY_SUPPORT_AUDIO_SOURCE_UNPROCESSED)
                    ?.toBoolean(),
            lowLatency = packages.hasSystemFeature(PackageManager.FEATURE_AUDIO_LOW_LATENCY),
            proAudio = packages.hasSystemFeature(PackageManager.FEATURE_AUDIO_PRO),
            nativeSampleRate =
                audio?.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toLongOrNull(),
            nativeFramesPerBuffer =
                audio?.getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER)?.toLongOrNull(),
        )
    }
}
