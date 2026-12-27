package io.github.jedzqer.qingxu

import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
