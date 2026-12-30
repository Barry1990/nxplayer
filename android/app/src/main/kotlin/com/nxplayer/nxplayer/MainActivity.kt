package com.nxplayer.nxplayer

import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val brightnessChannel = "com.nxplayer.nxplayer/screen_brightness"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, brightnessChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "get" -> {
                        val value = window.attributes.screenBrightness
                        if (value < 0f) {
                            result.success(null)
                        } else {
                            result.success(value.toDouble().coerceIn(0.0, 1.0))
                        }
                    }
                    "set" -> {
                        val brightness = (call.argument<Number>("value")?.toFloat() ?: 0.5f)
                            .coerceIn(0.01f, 1.0f)
                        val attrs = window.attributes
                        attrs.screenBrightness = brightness
                        window.attributes = attrs
                        result.success(null)
                    }
                    "reset" -> {
                        val attrs = window.attributes
                        attrs.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        window.attributes = attrs
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
