package com.example.jetlag_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.os.CancellationSignal
import androidx.core.util.Consumer
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the active lobby session connected when the app is minimized or swiped
 * away from Recents. While MainActivity is alive, this foreground service
 * prevents OS throttling of SSE/polling; once MainActivity is destroyed, it runs
 * the headless Dart entrypoint [jetLagBackgroundSyncMain] so incoming
 * questions, curses, answers, and phase transitions still deliver push alerts.
 */
class LobbySyncForegroundService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    private fun acquireWakeLock() {
        try {
            val existing = wakeLock
            if (existing != null && existing.isHeld) return
            val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
                ?: return
            val wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG).apply {
                setReferenceCounted(false)
                acquire(WAKE_LOCK_TIMEOUT_MS)
            }
            wakeLock = wl
        } catch (_: Throwable) {
            // Best effort on restrictive OEM power policies.
        }
    }

    private fun releaseWakeLock() {
        try {
            val wl = wakeLock
            wakeLock = null
            if (wl != null && wl.isHeld) {
                wl.release()
            }
        } catch (_: Throwable) {
            // Ignore already-released wake lock.
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_ACTIVE, false)) {
            releaseWakeLock()
            stopBackgroundEngine()
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val roomCode = prefs.getString(KEY_ROOM_CODE, "") ?: ""
        val roleLabel = prefs.getString(KEY_ROLE_LABEL, "Player") ?: "Player"
        val phaseLabel = prefs.getString(KEY_PHASE_LABEL, "Lobby") ?: "Lobby"

        ensureNotificationChannel(this)
        val notification = buildStatusNotification(
            context = this,
            roomCode = roomCode,
            roleLabel = roleLabel,
            phaseLabel = phaseLabel,
        )
        val hasLocationPermission =
            ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.ACCESS_FINE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED ||
                ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.ACCESS_COARSE_LOCATION,
                ) == PackageManager.PERMISSION_GRANTED
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val baseType = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                val fullType = if (hasLocationPermission) {
                    baseType or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                } else {
                    baseType
                }
                try {
                    ServiceCompat.startForeground(
                        this,
                        FOREGROUND_NOTIFICATION_ID,
                        notification,
                        fullType,
                    )
                } catch (_: SecurityException) {
                    ServiceCompat.startForeground(
                        this,
                        FOREGROUND_NOTIFICATION_ID,
                        notification,
                        baseType,
                    )
                }
            } else {
                startForeground(FOREGROUND_NOTIFICATION_ID, notification)
            }
        } catch (t: Throwable) {
            Log.w(TAG, "startForeground failed during restart", t)
        }
        acquireWakeLock()

        if (!isMainEngineAlive) {
            ensureBackgroundEngineStarted(applicationContext)
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        val appCtx = applicationContext
        if (!isServiceActiveInPrefs(appCtx)) return
        if (!isMainEngineAlive) {
            ensureBackgroundEngineStarted(appCtx)
            return
        }
        // Re-assert foreground service and probe shortly in case onDestroy/
        // cleanUpFlutterEngine runs slightly after task removal or is delayed by OEMs.
        try {
            ContextCompat.startForegroundService(
                appCtx,
                Intent(appCtx, LobbySyncForegroundService::class.java),
            )
        } catch (_: Throwable) {
        }
        for (delayMs in longArrayOf(250L, 700L, 1500L)) {
            mainHandler.postDelayed({
                if (!isMainEngineAlive && isServiceActiveInPrefs(appCtx)) {
                    ensureBackgroundEngineStarted(appCtx)
                }
            }, delayMs)
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        releaseWakeLock()
        stopBackgroundEngine()
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        releaseWakeLock()
        stopBackgroundEngine()
        super.onDestroy()
    }

    companion object {
        const val CHANNEL_NAME = "com.example.jetlag_app/lobby_sync"
        private const val TAG = "LobbySyncService"
        private const val WAKE_LOCK_TAG = "JetLag:LobbySyncWakeLock"
        private const val WAKE_LOCK_TIMEOUT_MS = 6L * 60L * 60L * 1000L
        private const val PREFS_NAME = "jetlag_lobby_service"
        private const val KEY_ACTIVE = "lobby_bg_active"
        private const val KEY_ROOM_CODE = "room_code"
        private const val KEY_ROLE_LABEL = "role_label"
        private const val KEY_PHASE_LABEL = "phase_label"
        private const val STATUS_CHANNEL_ID = "jetlag_lobby_status"
        private const val FOREGROUND_NOTIFICATION_ID = 941201

        @Volatile
        var isMainEngineAlive: Boolean = false
            private set

        @Volatile
        private var backgroundEngine: FlutterEngine? = null

        @Volatile
        private var launchedFromLobbyNotification: Boolean = false

        fun markLaunchedFromIntent(intent: Intent?) {
            if (intent?.getBooleanExtra(EXTRA_FROM_LOBBY_STATUS_NOTIF, false) == true) {
                launchedFromLobbyNotification = true
                intent.removeExtra(EXTRA_FROM_LOBBY_STATUS_NOTIF)
            }
        }

        fun consumeLaunchedFromLobbyNotification(): Boolean {
            val was = launchedFromLobbyNotification
            launchedFromLobbyNotification = false
            return was
        }

        private val mainHandler = Handler(Looper.getMainLooper())

        fun registerMethodChannel(context: Context, engine: FlutterEngine) {
            MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
                .setMethodCallHandler { call, result ->
                    when (call.method) {
                        "startOrUpdate" -> {
                            val roomCode = call.argument<String>("roomCode") ?: ""
                            val roleLabel = call.argument<String>("roleLabel") ?: "Player"
                            val phaseLabel = call.argument<String>("phaseLabel") ?: "Lobby"
                            startOrUpdate(context.applicationContext, roomCode, roleLabel, phaseLabel)
                            result.success(null)
                        }
                        "stop" -> {
                            stop(context.applicationContext)
                            result.success(null)
                        }
                        "consumeLaunchedFromLobbyNotification" -> {
                            result.success(consumeLaunchedFromLobbyNotification())
                        }
                        "openUrl" -> {
                            val url = call.argument<String>("url") ?: ""
                            if (url.isNotEmpty()) {
                                try {
                                    val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    context.applicationContext.startActivity(viewIntent)
                                    result.success(true)
                                } catch (_: Throwable) {
                                    result.success(false)
                                }
                            } else {
                                result.success(false)
                            }
                        }
                        "getBackgroundLocation" -> {
                            fetchBackgroundLocation(context.applicationContext, result)
                        }
                        else -> result.notImplemented()
                    }
                }
        }

        fun onMainEngineAttached(context: Context) {
            isMainEngineAlive = true
            stopBackgroundEngine()
        }

        fun onMainEngineDetached(context: Context) {
            isMainEngineAlive = false
            val appCtx = context.applicationContext
            if (isServiceActiveInPrefs(appCtx)) {
                mainHandler.post {
                    if (!isMainEngineAlive && isServiceActiveInPrefs(appCtx)) {
                        try {
                            ContextCompat.startForegroundService(
                                appCtx,
                                Intent(appCtx, LobbySyncForegroundService::class.java),
                            )
                        } catch (_: Throwable) {
                            // Best effort on restrictive OEM background states; if
                            // startForegroundService is restricted while the service is
                            // already alive, start the headless engine directly.
                            ensureBackgroundEngineStarted(appCtx)
                        }
                    }
                }
            }
        }

        fun isServiceActiveInPrefs(context: Context): Boolean {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return prefs.getBoolean(KEY_ACTIVE, false)
        }

        private fun fetchBackgroundLocation(
            appContext: Context,
            result: MethodChannel.Result,
        ) {
            val hasFine = ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.ACCESS_FINE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            val hasCoarse = ContextCompat.checkSelfPermission(
                appContext,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            if (!hasFine && !hasCoarse) {
                result.success(null)
                return
            }
            val lm = appContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            if (lm == null) {
                result.success(null)
                return
            }

            val providers = buildList {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    add(LocationManager.FUSED_PROVIDER)
                }
                add(LocationManager.GPS_PROVIDER)
                add(LocationManager.NETWORK_PROVIDER)
            }.filter { provider ->
                try {
                    lm.isProviderEnabled(provider)
                } catch (_: Throwable) {
                    false
                }
            }

            val now = System.currentTimeMillis()
            var bestLast: Location? = null
            for (provider in providers) {
                val loc = try {
                    lm.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    null
                } catch (_: Throwable) {
                    null
                }
                if (loc != null && now - loc.time <= 20_000L) {
                    if (bestLast == null || loc.time > bestLast.time) {
                        bestLast = loc
                    }
                }
            }
            if (bestLast != null) {
                result.success(mapOf("lat" to bestLast.latitude, "lng" to bestLast.longitude))
                return
            }
            if (providers.isEmpty()) {
                result.success(null)
                return
            }

            val cancelSignal = CancellationSignal()
            var completed = false
            val finish = { loc: Location? ->
                if (!completed) {
                    completed = true
                    cancelSignal.cancel()
                    if (loc != null) {
                        result.success(mapOf("lat" to loc.latitude, "lng" to loc.longitude))
                    } else {
                        result.success(null)
                    }
                }
            }

            mainHandler.postDelayed({ finish(null) }, 7500L)
            try {
                LocationManagerCompat.getCurrentLocation(
                    lm,
                    providers.first(),
                    cancelSignal,
                    ContextCompat.getMainExecutor(appContext),
                    Consumer { loc ->
                        if (loc != null) {
                            finish(loc)
                        } else if (providers.size > 1 && !completed) {
                            try {
                                LocationManagerCompat.getCurrentLocation(
                                    lm,
                                    providers[1],
                                    cancelSignal,
                                    ContextCompat.getMainExecutor(appContext),
                                    Consumer { fallback -> finish(fallback) },
                                )
                            } catch (_: Throwable) {
                                finish(null)
                            }
                        } else {
                            finish(null)
                        }
                    },
                )
            } catch (_: Throwable) {
                finish(null)
            }
        }

        fun startOrUpdate(
            context: Context,
            roomCode: String,
            roleLabel: String,
            phaseLabel: String,
        ) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ACTIVE, true)
                .putString(KEY_ROOM_CODE, roomCode)
                .putString(KEY_ROLE_LABEL, roleLabel)
                .putString(KEY_PHASE_LABEL, phaseLabel)
                .commit()
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, LobbySyncForegroundService::class.java),
                )
            } catch (_: Throwable) {
                // Ignore if OS rejects foreground start in background restrictions.
            }
        }

        fun stop(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_ACTIVE, false).commit()
            stopBackgroundEngine()
            try {
                context.stopService(Intent(context, LobbySyncForegroundService::class.java))
            } catch (_: Throwable) {
                // Ignore if already stopped.
            }
        }

        fun stopBackgroundEngine() {
            val engine = backgroundEngine ?: return
            backgroundEngine = null
            try {
                engine.destroy()
            } catch (_: Throwable) {
                // Best effort cleanup.
            }
        }

        private fun ensureBackgroundEngineStarted(appContext: Context) {
            if (isMainEngineAlive || backgroundEngine != null) return
            try {
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(appContext)
                loader.ensureInitializationComplete(appContext, null)
                val engine = FlutterEngine(appContext)
                backgroundEngine = engine
                registerMethodChannel(appContext, engine)
                val entrypoint = DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:jetlag_app/services/notification_background_handler.dart",
                    "jetLagBackgroundSyncMain",
                )
                engine.dartExecutor.executeDartEntrypoint(entrypoint)
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to start background sync engine", t)
                backgroundEngine?.let {
                    try {
                        it.destroy()
                    } catch (_: Throwable) {
                    }
                }
                backgroundEngine = null
            }
        }

        private fun ensureNotificationChannel(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            if (nm.getNotificationChannel(STATUS_CHANNEL_ID) != null) return
            val channel = NotificationChannel(
                STATUS_CHANNEL_ID,
                "Lobby Connection",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Keeps your live lobby connection active while the app is closed"
                setShowBadge(false)
                enableLights(false)
                enableVibration(false)
                setSound(null, null)
            }
            nm.createNotificationChannel(channel)
        }

        private fun buildStatusNotification(
            context: Context,
            roomCode: String,
            roleLabel: String,
            phaseLabel: String,
        ): Notification {
            val launchIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_FROM_LOBBY_STATUS_NOTIF, true)
            }
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pendingIntent = PendingIntent.getActivity(
                context,
                FOREGROUND_NOTIFICATION_ID,
                launchIntent,
                pendingFlags,
            )
            val title = if (roomCode.isNotEmpty()) {
                "Jet Lag • Lobby $roomCode"
            } else {
                "Jet Lag • Lobby Connected"
            }
            return NotificationCompat.Builder(context, STATUS_CHANNEL_ID)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setColor(0xFF202F40.toInt())
                .setContentTitle(title)
                .setContentText("$phaseLabel ($roleLabel) • Notifications active")
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
                .setContentIntent(pendingIntent)
                .build()
        }

        const val EXTRA_FROM_LOBBY_STATUS_NOTIF = "jetlag_from_lobby_notif"
    }
}
