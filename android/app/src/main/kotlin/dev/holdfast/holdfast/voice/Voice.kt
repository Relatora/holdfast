package dev.holdfast.holdfast.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale

/**
 * Channel `holdfast/voice`: `say(text)` speaks with the phone's own
 * text-to-speech, `stop()` cuts it off.
 *
 * It is played as navigation guidance: music goes quieter for a sentence and
 * comes back, and Android Auto sends it to the car's speakers. The engine
 * starts with the first sentence and is let go with the app.
 */
class Voice(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val sound = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()
    private val focus: AudioFocusRequest? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(sound).build()
    } else {
        null
    }

    private var engine: TextToSpeech? = null
    private var ready = false

    /** What to say once the engine is up, and who is waiting to hear. */
    private var waiting: Pair<String, MethodChannel.Result>? = null
    private var count = 0

    private val channel = MethodChannel(messenger, "holdfast/voice").apply {
        setMethodCallHandler { call, result ->
            when (call.method) {
                "say" -> say(call.arguments as String, result)
                "stop" -> {
                    waiting?.second?.success(false)
                    waiting = null
                    engine?.stop()
                    quiet()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun say(text: String, result: MethodChannel.Result) {
        val engine = engine
        if (engine != null && ready) return result.success(speak(engine, text))
        // Only the newest sentence is worth saying late.
        waiting?.second?.success(false)
        waiting = text to result
        if (engine == null) this.engine = TextToSpeech(context) { status -> main.post { started(status) } }
    }

    private fun started(status: Int) {
        val engine = engine ?: return
        val (text, result) = waiting ?: (null to null)
        waiting = null
        if (status != TextToSpeech.SUCCESS) {
            // No engine on this phone, or it is switched off. Ask again next time.
            engine.shutdown()
            this.engine = null
            result?.success(false)
            return
        }
        ready = true
        // The directions are written in English, whatever the phone speaks.
        if (engine.voice?.locale?.language != Locale.ENGLISH.language) engine.language = Locale.US
        engine.setAudioAttributes(sound)
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) = Unit

            override fun onDone(id: String?) = finished(id)

            @Deprecated("Deprecated in Java")
            override fun onError(id: String?) = finished(id)
        })
        if (text != null) result?.success(speak(engine, text))
    }

    private fun speak(engine: TextToSpeech, text: String): Boolean {
        if (focus != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.requestAudioFocus(focus)
        val said = engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, "${++count}") == TextToSpeech.SUCCESS
        if (!said) quiet()
        return said
    }

    /** Lets the music back up, unless the next sentence has begun already. */
    private fun finished(id: String?) {
        main.post { if (id == "$count") quiet() }
    }

    private fun quiet() {
        if (focus != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.abandonAudioFocusRequest(focus)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        quiet()
        engine?.shutdown()
        engine = null
        ready = false
    }
}
