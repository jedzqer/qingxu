package io.github.jedzqer.qingxu

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val voice = VoiceAudio()
    private var permission: MethodChannel.Result? = null

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, names, grants)
        if (code == 718) {
            permission?.success(grants.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED)
            permission = null
        }
    }

    override fun onDestroy() {
        voice.close()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qingxu/voice")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "permission" -> {
                            val mic = android.Manifest.permission.RECORD_AUDIO
                            if (checkSelfPermission(mic) == android.content.pm.PackageManager.PERMISSION_GRANTED) {
                                result.success(true)
                            } else if (permission != null) {
                                result.success(false)
                            } else {
                                permission = result
                                requestPermissions(arrayOf(mic), 718)
                            }
                        }
                        "start" -> { voice.start(); result.success(null) }
                        "read" -> result.success(voice.read())
                        "write" -> result.success(voice.write(call.arguments as ByteArray))
                        "flush" -> { voice.flush(); result.success(null) }
                        "stop" -> { voice.close(); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    voice.close()
                    result.error("audio", "Audio device unavailable", null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qingxu/network")
            .setMethodCallHandler { call, result ->
                if (call.method == "wifi") {
                    val manager = getSystemService(ConnectivityManager::class.java)
                    val caps = manager.getNetworkCapabilities(manager.activeNetwork)
                    result.success(caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true)
                } else {
                    result.notImplemented()
                }
            }
    }
}
