package io.github.jedzqer.qingxu

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler

// Non-blocking transfers keep device I/O off the UI thread's critical path.
class VoiceAudio {
    private var mic: AudioRecord? = null
    private var speaker: AudioTrack? = null
    private var echo: AcousticEchoCanceler? = null
    private val buffer = ByteArray(9600)

    @SuppressLint("MissingPermission")
    fun start() {
        close()
        val pcm = AudioFormat.ENCODING_PCM_16BIT
        val input = AudioFormat.CHANNEL_IN_MONO
        val output = AudioFormat.CHANNEL_OUT_MONO
        mic = AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, 24000, input, pcm,
            maxOf(19200, AudioRecord.getMinBufferSize(24000, input, pcm)))
        if (AcousticEchoCanceler.isAvailable()) {
            echo = AcousticEchoCanceler.create(mic!!.audioSessionId)
            echo?.enabled = true
        }
        speaker = AudioTrack.Builder().setAudioFormat(AudioFormat.Builder()
            .setEncoding(pcm).setSampleRate(24000).setChannelMask(output).build())
            .setBufferSizeInBytes(maxOf(4800, AudioTrack.getMinBufferSize(24000, output, pcm)))
            .build()
        speaker!!.play()
        mic!!.startRecording()
        check(mic!!.recordingState == AudioRecord.RECORDSTATE_RECORDING)
    }

    fun read(): ByteArray {
        val count = mic!!.read(buffer, 0, buffer.size, AudioRecord.READ_NON_BLOCKING)
        check(count >= 0)
        return buffer.copyOf(count)
    }

    fun write(data: ByteArray): Int {
        val count = speaker!!.write(data, 0, data.size, AudioTrack.WRITE_NON_BLOCKING)
        check(count >= 0)
        return count
    }

    fun flush() {
        speaker?.apply { pause(); flush(); play() }
    }

    fun close() {
        echo?.release()
        echo = null
        mic?.release()
        mic = null
        speaker?.release()
        speaker = null
    }
}
