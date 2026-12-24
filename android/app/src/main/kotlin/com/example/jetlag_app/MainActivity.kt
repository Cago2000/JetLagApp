package com.example.jetlag_app

import android.content.Intent
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Ensure any headless background sync engine yields cleanly before the
        // foreground UI engine initializes from SharedPreferences.
        LobbySyncForegroundService.onMainEngineAttached(applicationContext)
        LobbySyncForegroundService.markLaunchedFromIntent(intent)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightNavigationBars = false
        controller.isAppearanceLightStatusBars = false
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        LobbySyncForegroundService.registerMethodChannel(applicationContext, flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        LobbySyncForegroundService.onMainUiResumed()
    }

    override fun onPause() {
        LobbySyncForegroundService.onMainUiPaused()
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        val changingConfig = isChangingConfigurations
        super.cleanUpFlutterEngine(flutterEngine)
        if (!changingConfig) {
            LobbySyncForegroundService.onMainEngineDetached(applicationContext)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        LobbySyncForegroundService.markLaunchedFromIntent(intent)
    }

    override fun onDestroy() {
        val changingConfig = isChangingConfigurations
        super.onDestroy()
        if (!changingConfig) {
            LobbySyncForegroundService.onMainEngineDetached(applicationContext)
        }
    }
}
