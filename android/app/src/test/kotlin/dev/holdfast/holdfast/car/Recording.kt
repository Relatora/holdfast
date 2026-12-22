package dev.holdfast.holdfast.car

import io.flutter.plugin.common.StandardMethodCodec
import java.io.DataInputStream
import java.io.EOFException
import java.nio.ByteBuffer

/**
 * Plays back what the phone really sent, recorded by
 * tool/record_car_test.dart, read by the codec the channel itself uses.
 */
object Recording {
    fun play(name: String, change: (String, MutableMap<Any?, Any?>) -> Unit = { _, _ -> }) {
        val stream = DataInputStream(checkNotNull(javaClass.getResourceAsStream("/car/$name.bin")).buffered())
        stream.use {
            while (true) {
                val size = try {
                    it.readInt()
                } catch (_: EOFException) {
                    return
                }
                val bytes = ByteArray(size).also(it::readFully)
                val buffer = ByteBuffer.allocateDirect(size).put(bytes).also(ByteBuffer::rewind)
                val call = StandardMethodCodec.INSTANCE.decodeMethodCall(buffer)
                @Suppress("UNCHECKED_CAST")
                (call.arguments as? MutableMap<Any?, Any?>)?.let { map -> change(call.method, map) }
                check(CarLink.receive(call.method, call.arguments)) { "The car doesn't know '${call.method}'" }
            }
        }
    }
}
