package com.readroot.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.speech.tts.TextToSpeech
import java.util.Locale
import com.google_mlkit_commons.GoogleMlKitCommonsPlugin
import com.google_mlkit_translation.GoogleMlKitTranslationPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts four small platform channels: PDFs opened from other apps
 * ([IncomingPdfs]), the daily reminder ([ReminderChannel]), text in scanned
 * pages ([PageOcr]) and "Translate" for a saved word.
 *
 * Flutter cannot send Android's ACTION_PROCESS_TEXT intent itself. That
 * intent is what opens Google Translate's floating "tap to translate" panel
 * over the app, so this is done natively. Without Google Translate installed,
 * the word opens in translate.google.com in the browser instead.
 */
class MainActivity : FlutterActivity() {
    private var speech: TextToSpeech? = null
    private var speechReady = false
    private var translateResult: MethodChannel.Result? = null
    private val incoming by lazy { IncomingPdfs(contentResolver) }
    private val reminder by lazy { ReminderChannel(this) }
    private val ocr by lazy { PageOcr(applicationContext) }

    override fun onStart() {
        super.onStart()
        DailyReminder.appVisible = true
        DailyReminder.dismiss(this)
    }

    override fun onStop() {
        DailyReminder.appVisible = false
        super.onStop()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (reminder.onPermissionResult(requestCode)) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNudgeChannel()
        // Only a fresh start: a recreated activity, or one reopened from the
        // recent apps, still carries the intent it has already handled.
        val reopened = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !reopened) incoming.offer(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        incoming.offer(intent)
    }

    /**
     * The channel friends' nudges arrive on ("nudges", named in the
     * manifest and by the pushNudge function). Creating it again only
     * updates its name, so this also follows a change of device language.
     */
    private fun createNudgeChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            "nudges",
            getString(R.string.nudge_channel_name),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply { description = getString(R.string.nudge_channel_description) }
        getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Some release engine creation paths don't attach ML Kit through the
        // generated registrant. Register both plugins explicitly and safely.
        if (!flutterEngine.plugins.has(GoogleMlKitCommonsPlugin::class.java)) {
            flutterEngine.plugins.add(GoogleMlKitCommonsPlugin())
        }
        if (!flutterEngine.plugins.has(GoogleMlKitTranslationPlugin::class.java)) {
            flutterEngine.plugins.add(GoogleMlKitTranslationPlugin())
        }
        incoming.attach(flutterEngine.dartExecutor.binaryMessenger)
        reminder.attach(flutterEngine.dartExecutor.binaryMessenger)
        ocr.attach(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "readroot/translate")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "translate" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val target = call.argument<String>("target") ?: "ar"
                        translate(text, target, result)
                    }
                    "speak" -> {
                        val text = call.argument<String>("text").orEmpty()
                        val language = call.argument<String>("language") ?: "en"
                        speak(text, language, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun speak(text: String, language: String, result: MethodChannel.Result) {
        val locale = if (language == "ar") Locale("ar") else Locale.US
        val engine = speech
        if (engine != null && speechReady) {
            val status = engine.setLanguage(locale)
            if (status == TextToSpeech.LANG_MISSING_DATA || status == TextToSpeech.LANG_NOT_SUPPORTED) {
                result.error("tts_language_unavailable", "No speech voice is installed for $language", null)
                return
            }
            result.success(engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "readroot-word"))
            return
        }
        speech = TextToSpeech(this) { status ->
            if (status != TextToSpeech.SUCCESS) {
                result.error("tts_unavailable", "Android text-to-speech could not start", null)
                return@TextToSpeech
            }
            speechReady = true
            val tts = speech ?: return@TextToSpeech
            val languageStatus = tts.setLanguage(locale)
            if (languageStatus == TextToSpeech.LANG_MISSING_DATA || languageStatus == TextToSpeech.LANG_NOT_SUPPORTED) {
                result.error("tts_language_unavailable", "No speech voice is installed for $language", null)
            } else {
                result.success(tts.speak(text, TextToSpeech.QUEUE_FLUSH, null, "readroot-word"))
            }
        }
    }

    override fun onDestroy() {
        speech?.stop()
        speech?.shutdown()
        speech = null
        incoming.close()
        reminder.close()
        ocr.close()
        super.onDestroy()
    }

    /** Launches Google Translate for a result, or falls back to the browser. */
    private fun translate(text: String, target: String, result: MethodChannel.Result) {
        val app = Intent(Intent.ACTION_PROCESS_TEXT)
            .setType("text/plain")
            .setPackage(GOOGLE_TRANSLATE)
            .putExtra(Intent.EXTRA_PROCESS_TEXT, text)
            // Request editable processing so compatible handlers can return
            // their output through EXTRA_PROCESS_TEXT.
            .putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, false)
        if (app.resolveActivity(packageManager) != null) {
            try {
                translateResult = result
                startActivityForResult(app, TRANSLATE_REQUEST)
                return
            } catch (_: ActivityNotFoundException) {
                translateResult = null
                // Fall through to the web.
            }
        }
        val url = Uri.parse("https://translate.google.com/")
            .buildUpon()
            .appendQueryParameter("sl", "auto")
            .appendQueryParameter("tl", target)
            .appendQueryParameter("text", text)
            .build()
        try {
            startActivity(Intent(Intent.ACTION_VIEW, url))
            result.success(mapOf("source" to "web", "text" to null))
        } catch (_: ActivityNotFoundException) {
            result.success(mapOf("source" to "none", "text" to null))
        }
    }

    @Deprecated("Deprecated in Android; retained for the platform result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != TRANSLATE_REQUEST) return
        val output = if (resultCode == RESULT_OK) {
            data?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString()
        } else null
        translateResult?.success(mapOf("source" to "app", "text" to output))
        translateResult = null
    }

    companion object {
        private const val GOOGLE_TRANSLATE = "com.google.android.apps.translate"
        private const val TRANSLATE_REQUEST = 9401
    }
}
