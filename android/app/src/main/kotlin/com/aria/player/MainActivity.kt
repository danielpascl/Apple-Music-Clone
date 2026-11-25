package com.aria.player

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Stays on [AudioServiceActivity] so the media session outlives the activity;
 * the only thing added here is the home-screen widget bridge.
 */
class MainActivity : AudioServiceActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.aria.player/widget",
        ).setMethodCallHandler { call, result ->
            val context = applicationContext
            when (call.method) {
                "update" -> {
                    AriaWidgetState.write(
                        context,
                        call.argument<String>("title").orEmpty(),
                        call.argument<String>("artist").orEmpty(),
                        call.argument<Boolean>("playing") ?: false,
                    )
                    AriaWidgetProvider.refresh(context)
                    result.success(null)
                }

                "clear" -> {
                    AriaWidgetState.clear(context)
                    AriaWidgetProvider.refresh(context)
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }
    }
}
