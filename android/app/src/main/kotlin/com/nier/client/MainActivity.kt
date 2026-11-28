package com.nier.client

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import com.nier.client.core.NierPlugin

class MainActivity : FlutterActivity() {

    private val nierPlugin = NierPlugin()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(nierPlugin)
    }
}
