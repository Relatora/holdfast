package dev.holdfast.holdfast.voice

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale

/**
 * Channel `holdfast/voice`: `say(text)` speaks with the phone's own
 * text-to-speech, `sayNext(text)` does so after what is being said, `play(wav)`
 * plays a short sound (16 bits, one channel), and `stop()` cuts them off.
 *
 * They are played as navigation guidance: music goes quieter meanwhile and
 * comes back, and Android Auto sends them to the car's speakers. The engine
 * starts with the first sentence and is let go with the app.
 */
class Voice(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val sound = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    /** One for both: two would let the music back up in the middle of a sentence. */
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
    private var speaking = false
    private var track: AudioTrack? = null

    private val channel = MethodChannel(messenger, "holdfast/voice").apply {
        setMethodCallHandler { call, result ->
            when (call.method) {
                "say" -> say(call.arguments as String, TextToSpeech.QUEUE_FLUSH, result)
                "sayNext" -> say(call.arguments as String, TextToSpeech.QUEUE_ADD, result)
                "play" -> result.success(play(call.arguments as ByteArray))
                "stop" -> {
                    waiting?.second?.success(false)
                    waiting = null
                    engine?.stop()
                    speaking = false
                    silence()
                    quiet()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun say(text: String, queue: Int, result: MethodChannel.Result) {
        val engine = engine
        if (engine != null && ready) return result.success(speak(engine, text, queue))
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
        if (text != null) result?.success(speak(engine, text, TextToSpeech.QUEUE_FLUSH))
    }

    private fun speak(engine: TextToSpeech, text: String, queue: Int): Boolean {
        duck()
        val said = engine.speak(text, queue, null, "${++count}") == TextToSpeech.SUCCESS
        speaking = said
        if (!said) quiet()
        return said
    }

    /** That was the last sentence, unless the next one has begun already. */
    private fun finished(id: String?) {
        main.post {
            if (id != "$count") return@post
            speaking = false
            quiet()
        }
    }

    private fun play(wav: ByteArray): Boolean {
        silence()
        val rate = ByteBuffer.wrap(wav).order(ByteOrder.LITTLE_ENDIAN).getInt(24)
        // A car takes a moment to open its speakers for us, and would swallow
        // the first note.
        val lead = rate / 1000 * LEAD_MILLIS * 2
        val samples = ByteArray(lead + wav.size - HEADER)
        wav.copyInto(samples, lead, HEADER)
        val format = AudioFormat.Builder()
            .setSampleRate(rate)
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()
        val next = try {
            AudioTrack(sound, format, samples.size, AudioTrack.MODE_STATIC, AudioManager.AUDIO_SESSION_ID_GENERATE)
        } catch (e: IllegalArgumentException) {
            Log.w("Holdfast", "No way to play a sound", e)
            return false
        }
        track = next
        duck()
        if (next.write(samples, 0, samples.size) != samples.size) {
            silence()
            quiet()
            return false
        }
        next.play()
        main.postDelayed({
            if (track === next) {
                silence()
                quiet()
            }
        }, samples.size * 500L / rate + 100)
        return true
    }

    private fun silence() {
        track?.release()
        track = null
    }

    private fun duck() {
        if (focus != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.requestAudioFocus(focus)
    }

    /** Lets the music back up once there is nothing more to hear. */
    private fun quiet() {
        if (speaking || track != null) return
        if (focus != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) audio.abandonAudioFocusRequest(focus)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        speaking = false
        silence()
        quiet()
        engine?.shutdown()
        engine = null
        ready = false
    }

    private companion object {
        /** What comes before the samples in a WAV file. */
        const val HEADER = 44
        const val LEAD_MILLIS = 150
    }
}
