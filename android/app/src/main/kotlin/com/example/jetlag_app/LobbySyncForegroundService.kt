package com.example.jetlag_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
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
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationListenerCompat
import androidx.core.location.LocationManagerCompat
import androidx.core.location.LocationRequestCompat
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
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
    private var activeLocationListener: LocationListenerCompat? = null

    override fun onCreate() {
        super.onCreate()
        runningInstance = this
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startContinuousLocationUpdatesIfNeeded(trackGps: Boolean) {
        if (!trackGps) {
            stopContinuousLocationUpdates()
            return
        }
        val appCtx = applicationContext
        if (!hasAnyLocationPermission(appCtx)) {
            stopContinuousLocationUpdates()
            return
        }
        if (activeLocationListener != null) return
        val lm = appCtx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return
        val providers = selectLocationProviders(lm)
        if (providers.isEmpty()) return

        val listener = object : LocationListenerCompat {
            override fun onLocationChanged(location: Location) {
                recordAndDispatchLocation(appCtx, location)
            }
        }
        val request = LocationRequestCompat.Builder(5000L)
            .setMinUpdateDistanceMeters(0f)
            .setMinUpdateIntervalMillis(4000L)
            .setQuality(LocationRequestCompat.QUALITY_HIGH_ACCURACY)
            .build()
        // Listen on the primary fused/GPS provider only so secondary providers
        // cannot overwrite fresh fixes when one signal gets stuck.
        val primaryProvider = providers.first()
        var registered = false
        try {
            LocationManagerCompat.requestLocationUpdates(
                lm,
                primaryProvider,
                request,
                listener,
                Looper.getMainLooper(),
            )
            registered = true
        } catch (_: SecurityException) {
        } catch (_: Throwable) {
        }
        if (!registered && providers.size > 1) {
            for (fallbackProvider in providers.drop(1)) {
                try {
                    LocationManagerCompat.requestLocationUpdates(
                        lm,
                        fallbackProvider,
                        request,
                        listener,
                        Looper.getMainLooper(),
                    )
                    registered = true
                    break
                } catch (_: SecurityException) {
                } catch (_: Throwable) {
                }
            }
        }
        if (registered) {
            activeLocationListener = listener
            scheduleNativeHeartbeat(appCtx)
            val stale = latestNativeLocation?.let {
                System.currentTimeMillis() - it.time > 15_000L
            } ?: true
            if (stale) {
                val quickSignal = CancellationSignal()
                try {
                    LocationManagerCompat.getCurrentLocation(
                        lm,
                        providers.first(),
                        quickSignal,
                        ContextCompat.getMainExecutor(appCtx),
                        Consumer { loc ->
                            if (loc != null) {
                                recordAndDispatchLocation(appCtx, loc)
                            }
                        },
                    )
                } catch (_: Throwable) {
                }
            } else {
                latestNativeLocation?.let { loc ->
                    publishNativeToOpenLobbiesIfEligible(appCtx, loc)
                }
            }
        }
    }

    private fun stopContinuousLocationUpdates() {
        cancelNativeHeartbeat()
        val listener = activeLocationListener ?: return
        activeLocationListener = null
        val lm = applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return
        try {
            LocationManagerCompat.removeUpdates(lm, listener)
        } catch (_: Throwable) {
        }
    }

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
            stopContinuousLocationUpdates()
            stopBackgroundEngine()
            lastFgsHasLocation = false
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }

        val roomCode = prefs.getString(KEY_ROOM_CODE, "") ?: ""
        val roleLabel = prefs.getString(KEY_ROLE_LABEL, "Player") ?: "Player"
        val phaseLabel = prefs.getString(KEY_PHASE_LABEL, "Lobby") ?: "Lobby"
        val trackGps = prefs.getBoolean(KEY_TRACK_GPS, false)

        ensureNotificationChannel(this)
        val notification = buildStatusNotification(
            context = this,
            roomCode = roomCode,
            roleLabel = roleLabel,
            phaseLabel = phaseLabel,
        )
        val hasLocationPermission = hasAnyLocationPermission(this)
        val canStartLocationFgs = trackGps &&
            hasLocationPermission &&
            (isMainEngineAlive || hasBackgroundLocationPermission(this))
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val baseType = ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                val fullType = if (canStartLocationFgs) {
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
                    lastFgsHasLocation = canStartLocationFgs
                } catch (_: SecurityException) {
                    ServiceCompat.startForeground(
                        this,
                        FOREGROUND_NOTIFICATION_ID,
                        notification,
                        baseType,
                    )
                    lastFgsHasLocation = false
                }
            } else {
                startForeground(FOREGROUND_NOTIFICATION_ID, notification)
                lastFgsHasLocation = trackGps && hasLocationPermission
            }
        } catch (t: Throwable) {
            Log.w(TAG, "startForeground failed during restart", t)
            lastFgsHasLocation = false
        }
        val shouldTrackGps = trackGps && lastFgsHasLocation
        if (shouldTrackGps) {
            // Avoid holding a continuous 6h PARTIAL_WAKE_LOCK; acquire a short
            // scoped wake lock only around actual network flushes instead.
            releaseWakeLock()
            startContinuousLocationUpdatesIfNeeded(true)
        } else {
            stopContinuousLocationUpdates()
            releaseWakeLock()
        }

        if (!isMainEngineAlive) {
            ensureBackgroundEngineStarted(applicationContext)
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        isMainUiForeground = false
        val appCtx = applicationContext
        if (!isServiceActiveInPrefs(appCtx)) return
        latestNativeLocation?.let { loc ->
            publishNativeToOpenLobbiesIfEligible(appCtx, loc)
        }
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
        val prefs = applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val trackGps = prefs.getBoolean(KEY_TRACK_GPS, false)
        val canKeepLocationOnly = Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
            fgsType == ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC &&
            prefs.getBoolean(KEY_ACTIVE, false) &&
            trackGps &&
            hasAnyLocationPermission(applicationContext) &&
            hasBackgroundLocationPermission(applicationContext)
        if (canKeepLocationOnly) {
            try {
                val notification = buildStatusNotification(
                    context = this,
                    roomCode = prefs.getString(KEY_ROOM_CODE, "") ?: "",
                    roleLabel = prefs.getString(KEY_ROLE_LABEL, "Player") ?: "Player",
                    phaseLabel = prefs.getString(KEY_PHASE_LABEL, "Lobby") ?: "Lobby",
                )
                ServiceCompat.startForeground(
                    this,
                    FOREGROUND_NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
                )
                lastFgsHasLocation = true
                return
            } catch (_: Throwable) {
            }
        }
        releaseWakeLock()
        stopContinuousLocationUpdates()
        stopBackgroundEngine()
        lastFgsHasLocation = false
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        if (runningInstance === this) {
            runningInstance = null
        }
        releaseWakeLock()
        stopContinuousLocationUpdates()
        stopBackgroundEngine()
        lastFgsHasLocation = false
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
        private const val KEY_TRACK_GPS = "lobby_track_gps"
        private const val KEY_LIVE_LOBBIES_JSON = "live_lobbies_json"
        private const val STATUS_CHANNEL_ID = "jetlag_lobby_status"
        private const val FOREGROUND_NOTIFICATION_ID = 941201

        private data class LiveLobbyTarget(
            val roomCode: String,
            val relayBaseUrl: String,
            val team: String,
            val playerName: String,
            val playerId: String,
            val allowStationaryFallback: Boolean = true,
        )

        @Volatile
        private var runningInstance: LobbySyncForegroundService? = null

        @Volatile
        var isMainEngineAlive: Boolean = false
            private set

        @Volatile
        var isMainUiForeground: Boolean = false
            private set

        @Volatile
        private var lastFgsHasLocation: Boolean = false

        @Volatile
        private var latestNativeLocation: Location? = null

        @Volatile
        private var lastNativeFixTimeMs: Long = 0L

        @Volatile
        private var mainUiResumedAtMs: Long = 0L

        @Volatile
        private var cachedLiveLobbies: List<LiveLobbyTarget>? = null

        @Volatile
        private var backgroundEngine: FlutterEngine? = null

        @Volatile
        private var mainMethodChannel: MethodChannel? = null

        @Volatile
        private var backgroundMethodChannel: MethodChannel? = null

        @Volatile
        private var launchedFromLobbyNotification: Boolean = false

        private val networkExecutor = Executors.newSingleThreadExecutor()
        private val lastNativePublished = ConcurrentHashMap<String, Pair<Location, Long>>()
        private val inFlightPublishKeys = ConcurrentHashMap.newKeySet<String>()
        private var heartbeatRunnable: Runnable? = null

        fun onMainUiResumed() {
            isMainUiForeground = true
            mainUiResumedAtMs = System.currentTimeMillis()
        }

        fun onMainUiPaused() {
            isMainUiForeground = false
        }

        private fun scheduleNativeHeartbeat(appCtx: Context) {
            cancelNativeHeartbeat()
            // Do not re-publish cached stationary fixes on a timer; only live
            // movement callbacks with fresh fix timestamps are pushed to lobbies.
        }

        private fun cancelNativeHeartbeat() {
            heartbeatRunnable?.let { mainHandler.removeCallbacks(it) }
            heartbeatRunnable = null
        }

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

        fun registerMethodChannel(
            context: Context,
            engine: FlutterEngine,
            isBackground: Boolean = false,
        ) {
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            if (isBackground) {
                backgroundMethodChannel = channel
            } else {
                mainMethodChannel = channel
            }
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startOrUpdate" -> {
                        val roomCode = call.argument<String>("roomCode") ?: ""
                        val roleLabel = call.argument<String>("roleLabel") ?: "Player"
                        val phaseLabel = call.argument<String>("phaseLabel") ?: "Lobby"
                        val trackGps = call.argument<Boolean>("trackGps") ?: false
                        val rawLobbies = call.argument<List<Map<String, Any?>>>("liveLobbies")
                        val targets = parseTargetsFromMaps(rawLobbies)
                        startOrUpdate(
                            context.applicationContext,
                            roomCode,
                            roleLabel,
                            phaseLabel,
                            trackGps,
                            targets,
                        )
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
                    "getBackgroundReadiness" -> {
                        result.success(getBackgroundReadinessMap(context.applicationContext))
                    }
                    "openAppSettings" -> {
                        result.success(openAppSettings(context.applicationContext))
                    }
                    "openBatterySettings" -> {
                        result.success(openBatterySettings(context.applicationContext))
                    }
                    "openLocationSourceSettings" -> {
                        result.success(openLocationSourceSettings(context.applicationContext))
                    }
                    "markDartLocationPublished" -> {
                        val roomCode = normalizeRoomCode(call.argument<String>("roomCode") ?: "")
                        val team = (call.argument<String>("team") ?: "").trim()
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        if (roomCode.isNotEmpty() && team.isNotEmpty() && lat != null && lng != null) {
                            val nowMs = System.currentTimeMillis()
                            val loc = Location("dart").apply {
                                latitude = lat
                                longitude = lng
                                time = nowMs
                            }
                            lastNativePublished["$roomCode|$team"] = Pair(loc, nowMs)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        fun onMainEngineAttached(context: Context) {
            isMainEngineAlive = true
            mainUiResumedAtMs = System.currentTimeMillis()
            stopBackgroundEngine()
        }

        fun onMainEngineDetached(context: Context) {
            isMainEngineAlive = false
            isMainUiForeground = false
            mainMethodChannel = null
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

        private fun hasAnyLocationPermission(context: Context): Boolean {
            val hasFine = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_FINE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            val hasCoarse = ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
            return hasFine || hasCoarse
        }

        private fun hasBackgroundLocationPermission(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
            return ContextCompat.checkSelfPermission(
                context,
                Manifest.permission.ACCESS_BACKGROUND_LOCATION,
            ) == PackageManager.PERMISSION_GRANTED
        }

        private fun isIgnoringBatteryOptimizations(context: Context): Boolean {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
            val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return true
            return pm.isIgnoringBatteryOptimizations(context.packageName)
        }

        private fun getBackgroundReadinessMap(context: Context): Map<String, Any> {
            val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            val locationEnabled = if (lm != null) {
                try {
                    LocationManagerCompat.isLocationEnabled(lm)
                } catch (_: Throwable) {
                    true
                }
            } else {
                false
            }
            return mapOf(
                "hasLocationPermission" to hasAnyLocationPermission(context),
                "hasBackgroundLocationPermission" to hasBackgroundLocationPermission(context),
                "ignoringBatteryOptimizations" to isIgnoringBatteryOptimizations(context),
                "locationServiceEnabled" to locationEnabled,
                "foregroundLocationServiceActive" to lastFgsHasLocation,
            )
        }

        private fun openAppSettings(appContext: Context): Boolean {
            return try {
                val intent = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", appContext.packageName, null),
                ).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                appContext.startActivity(intent)
                true
            } catch (_: Throwable) {
                false
            }
        }

        private fun openBatterySettings(appContext: Context): Boolean {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                try {
                    val intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    appContext.startActivity(intent)
                    return true
                } catch (_: Throwable) {
                }
            }
            return openAppSettings(appContext)
        }

        private fun openLocationSourceSettings(appContext: Context): Boolean {
            return try {
                val intent = Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                appContext.startActivity(intent)
                true
            } catch (_: Throwable) {
                openAppSettings(appContext)
            }
        }

        private fun selectLocationProviders(lm: LocationManager): List<String> = buildList {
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

        private fun normalizeRoomCode(raw: String): String {
            var clean = raw.trim().uppercase()
            if (clean.startsWith("JET-")) {
                clean = clean.substring(4).trim()
            }
            return clean
        }

        private fun topicForRoom(roomCode: String): String {
            val clean = normalizeRoomCode(roomCode)
                .lowercase()
                .replace(Regex("[^a-z0-9]+"), "-")
                .replace(Regex("^-+|-+$"), "")
            return "jetlag-hs-${if (clean.isEmpty()) "default" else clean}"
        }

        private fun isFirebaseUrl(relayBaseUrl: String): Boolean {
            val trimmed = relayBaseUrl.trim()
            if (trimmed.isEmpty()) return false
            val host = try {
                Uri.parse(trimmed).host?.lowercase() ?: trimmed.lowercase()
            } catch (_: Throwable) {
                trimmed.lowercase()
            }
            return host.endsWith(".firebasedatabase.app") ||
                host.endsWith(".firebaseio.com")
        }

        private fun parseTargetsFromMaps(raw: List<Map<String, Any?>>?): List<LiveLobbyTarget> {
            if (raw.isNullOrEmpty()) return emptyList()
            val out = ArrayList<LiveLobbyTarget>(raw.size)
            for (item in raw) {
                val room = normalizeRoomCode((item["roomCode"] as? String) ?: "")
                val relay = ((item["relayBaseUrl"] as? String) ?: "").trim()
                val team = ((item["team"] as? String) ?: "").trim().ifEmpty { "seeker" }
                val playerName = ((item["playerName"] as? String) ?: "").trim()
                val playerId = ((item["playerId"] as? String) ?: "").trim()
                val allowFallback = (item["allowStationaryFallback"] as? Boolean) ?: true
                if (room.isNotEmpty() && relay.isNotEmpty()) {
                    out.add(LiveLobbyTarget(room, relay, team, playerName, playerId, allowFallback))
                }
            }
            return out
        }

        private fun encodeTargetsJson(targets: List<LiveLobbyTarget>): String {
            val arr = JSONArray()
            for (t in targets) {
                val obj = JSONObject()
                obj.put("roomCode", t.roomCode)
                obj.put("relayBaseUrl", t.relayBaseUrl)
                obj.put("team", t.team)
                obj.put("playerName", t.playerName)
                obj.put("playerId", t.playerId)
                obj.put("allowStationaryFallback", t.allowStationaryFallback)
                arr.put(obj)
            }
            return arr.toString()
        }

        private fun loadLiveLobbyTargets(appCtx: Context): List<LiveLobbyTarget> {
            cachedLiveLobbies?.let { return it }
            val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val json = prefs.getString(KEY_LIVE_LOBBIES_JSON, null) ?: return emptyList()
            return try {
                val arr = JSONArray(json)
                val parsed = ArrayList<LiveLobbyTarget>(arr.length())
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val room = normalizeRoomCode(obj.optString("roomCode", ""))
                    val relay = obj.optString("relayBaseUrl", "").trim()
                    val team = obj.optString("team", "seeker").trim().ifEmpty { "seeker" }
                    val player = obj.optString("playerName", "").trim()
                    val playerId = obj.optString("playerId", "").trim()
                    val allowFallback = obj.optBoolean("allowStationaryFallback", true)
                    if (room.isNotEmpty() && relay.isNotEmpty()) {
                        parsed.add(LiveLobbyTarget(room, relay, team, player, playerId, allowFallback))
                    }
                }
                cachedLiveLobbies = parsed
                parsed
            } catch (_: Throwable) {
                emptyList()
            }
        }

        private fun isLocationFresh(location: Location, maxAgeMs: Long): Boolean {
            val elapsedNanos = location.elapsedRealtimeNanos
            if (elapsedNanos > 0L) {
                val ageMs = (SystemClock.elapsedRealtimeNanos() - elapsedNanos) / 1_000_000L
                return ageMs <= maxAgeMs
            }
            if (location.time > 0L) {
                return System.currentTimeMillis() - location.time <= maxAgeMs
            }
            return true
        }

        private fun publishNativeToOpenLobbiesIfEligible(appCtx: Context, location: Location) {
            val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (!prefs.getBoolean(KEY_ACTIVE, false) ||
                !prefs.getBoolean(KEY_TRACK_GPS, false)
            ) {
                return
            }
            val targets = loadLiveLobbyTargets(appCtx)
            if (targets.isEmpty()) return
            val activeRoom = normalizeRoomCode(prefs.getString(KEY_ROOM_CODE, "") ?: "")
            val uiInForeground = isMainUiForeground && isMainEngineAlive
            val nowMs = System.currentTimeMillis()
            if (!isLocationFresh(location, 20_000L)) {
                return
            }

            for (target in targets) {
                val key = "${target.roomCode}|${target.team}"
                if (inFlightPublishKeys.contains(key)) continue
                val prev = lastNativePublished[key]
                val isFirebase = isFirebaseUrl(target.relayBaseUrl)
                val distMoved = prev?.let { location.distanceTo(it.first) } ?: Float.MAX_VALUE
                val elapsedMs = prev?.let { nowMs - it.second } ?: Long.MAX_VALUE

                // When Flutter UI is actively in the foreground, Dart normally handles
                // the focused active room and reports back via markDartLocationPublished.
                // Keep a 55s native failsafe so open-app GPS never stalls even if Dart pauses.
                if (uiInForeground && target.roomCode == activeRoom) {
                    val sinceUiResumedMs = nowMs - mainUiResumedAtMs
                    val effectiveIdleMs = minOf(elapsedMs, sinceUiResumedMs)
                    val needsForegroundFailsafe = isFirebase &&
                        target.allowStationaryFallback &&
                        effectiveIdleMs >= 55_000L
                    if (!needsForegroundFailsafe) continue
                }

                val shouldSend = if (isFirebase) {
                    prev == null ||
                        (distMoved >= 5.0f && elapsedMs >= 4_000L) ||
                        distMoved >= 10.0f ||
                        elapsedMs >= 45_000L
                } else {
                    prev == null || distMoved >= 10.0f
                }
                if (!shouldSend) continue

                lastNativePublished[key] = Pair(Location(location), nowMs)
                inFlightPublishKeys.add(key)
                networkExecutor.execute {
                    try {
                        postOrPutLocationHttp(appCtx, target, location, nowMs)
                    } finally {
                        inFlightPublishKeys.remove(key)
                    }
                }
            }
        }

        private fun postOrPutLocationHttp(
            appCtx: Context,
            target: LiveLobbyTarget,
            location: Location,
            nowMs: Long,
        ) {
            var scopedWakeLock: PowerManager.WakeLock? = null
            try {
                try {
                    val pm = appCtx.getSystemService(Context.POWER_SERVICE) as? PowerManager
                    scopedWakeLock = pm?.newWakeLock(
                        PowerManager.PARTIAL_WAKE_LOCK,
                        "$WAKE_LOCK_TAG:publish",
                    )?.apply {
                        setReferenceCounted(false)
                        acquire(10_000L)
                    }
                } catch (_: Throwable) {
                }
                val topic = topicForRoom(target.roomCode)
                val sender = if (target.playerName.isNotEmpty()) {
                    target.playerName
                } else if (target.team == "hider") {
                    "Hider"
                } else {
                    "Seeker"
                }
                val fixTs = if (location.time > 0L) location.time else nowMs
                val body = JSONObject().apply {
                    put("kind", "group_gps")
                    put("team", target.team)
                    put("lat", location.latitude)
                    put("lng", location.longitude)
                    put("sender", sender)
                    if (target.playerId.isNotEmpty()) {
                        put("senderId", target.playerId)
                    }
                    put("ts", fixTs)
                }.toString()

                val isFirebase = isFirebaseUrl(target.relayBaseUrl)
                var base = target.relayBaseUrl.trim().replace(Regex("/+$"), "")
                if (isFirebase && base.endsWith(".json")) {
                    base = base.substring(0, base.length - 5).replace(Regex("/+$"), "")
                }
                val (authToken, appCheckToken) = if (isFirebase) {
                    resolveFirebaseTokens(appCtx)
                } else {
                    null to null
                }
                val targetUrl = if (isFirebase) {
                    val baseRoomUrl = "$base/rooms/$topic/gps/${target.team}.json"
                    if (!authToken.isNullOrBlank()) {
                        "$baseRoomUrl?auth=${URLEncoder.encode(authToken, "UTF-8")}"
                    } else {
                        baseRoomUrl
                    }
                } else {
                    "$base/$topic"
                }
                val conn = (URL(targetUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = if (isFirebase) "PUT" else "POST"
                    connectTimeout = 8000
                    readTimeout = 8000
                    doOutput = true
                    setRequestProperty(
                        "Content-Type",
                        if (isFirebase) {
                            "application/json; charset=UTF-8"
                        } else {
                            "text/plain; charset=UTF-8"
                        },
                    )
                    if (isFirebase && !appCheckToken.isNullOrBlank()) {
                        setRequestProperty("X-Firebase-AppCheck", appCheckToken)
                    }
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                    writer.write(body)
                }
                val code = conn.responseCode
                conn.disconnect()
                if (code !in 200..299) {
                    Log.w(TAG, "Native GPS publish HTTP $code for room ${target.roomCode}")
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Native GPS publish failed for room ${target.roomCode}: ${t.message}")
            } finally {
                try {
                    if (scopedWakeLock != null && scopedWakeLock.isHeld) {
                        scopedWakeLock.release()
                    }
                } catch (_: Throwable) {
                }
            }
        }

        @Volatile
        private var nativeAppCheckInstalled = false

        private fun resolveFirebaseTokens(appCtx: Context): Pair<String?, String?> {
            return try {
                val firebaseAppCls = Class.forName("com.google.firebase.FirebaseApp")
                val getApps = firebaseAppCls.getMethod("getApps", Context::class.java)
                val apps = getApps.invoke(null, appCtx) as? List<*>
                if (apps.isNullOrEmpty()) {
                    val initialized = firebaseAppCls
                        .getMethod("initializeApp", Context::class.java)
                        .invoke(null, appCtx)
                    if (initialized == null) return null to null
                }

                val taskCls = Class.forName("com.google.android.gms.tasks.Task")
                val tasksCls = Class.forName("com.google.android.gms.tasks.Tasks")
                val awaitMethod = tasksCls.getMethod(
                    "await",
                    taskCls,
                    Long::class.javaPrimitiveType,
                    TimeUnit::class.java,
                )

                var idToken: String? = null
                try {
                    val authCls = Class.forName("com.google.firebase.auth.FirebaseAuth")
                    val auth = authCls.getMethod("getInstance").invoke(null)
                    var user = authCls.getMethod("getCurrentUser").invoke(auth)
                    if (user == null) {
                        val signInTask = authCls.getMethod("signInAnonymously").invoke(auth)
                        awaitMethod.invoke(null, signInTask, 4L, TimeUnit.SECONDS)
                        user = authCls.getMethod("getCurrentUser").invoke(auth)
                    }
                    if (user != null) {
                        val tokenTask = user.javaClass
                            .getMethod("getIdToken", Boolean::class.javaPrimitiveType)
                            .invoke(user, false)
                        val tokenRes = awaitMethod.invoke(null, tokenTask, 4L, TimeUnit.SECONDS)
                        idToken = tokenRes?.javaClass?.getMethod("getToken")?.invoke(tokenRes) as? String
                    }
                } catch (t: Throwable) {
                    Log.w(TAG, "Native Firebase Auth token skipped: ${t.message}")
                }

                var appCheckToken: String? = null
                try {
                    val acCls = Class.forName("com.google.firebase.appcheck.FirebaseAppCheck")
                    val ac = acCls.getMethod("getInstance").invoke(null)
                    if (!nativeAppCheckInstalled) {
                        nativeAppCheckInstalled = true
                        try {
                            val isDebug = (appCtx.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
                            val factoryClsName = if (isDebug) {
                                "com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory"
                            } else {
                                "com.google.firebase.appcheck.playintegrity.PlayIntegrityAppCheckProviderFactory"
                            }
                            val factoryCls = Class.forName(factoryClsName)
                            val factory = factoryCls.getMethod("getInstance").invoke(null)
                            val providerFactoryCls = Class.forName(
                                "com.google.firebase.appcheck.AppCheckProviderFactory",
                            )
                            acCls.getMethod("installAppCheckProviderFactory", providerFactoryCls)
                                .invoke(ac, factory)
                        } catch (_: Throwable) {
                            // Ignore if already installed by FlutterFire
                        }
                    }
                    val acTask = acCls
                        .getMethod("getAppCheckToken", Boolean::class.javaPrimitiveType)
                        .invoke(ac, false)
                    val acRes = awaitMethod.invoke(null, acTask, 4L, TimeUnit.SECONDS)
                    appCheckToken = acRes?.javaClass?.getMethod("getToken")?.invoke(acRes) as? String
                } catch (t: Throwable) {
                    Log.w(TAG, "Native Firebase App Check token skipped: ${t.message}")
                }

                idToken to appCheckToken
            } catch (_: Throwable) {
                null to null
            }
        }

        private fun recordAndDispatchLocation(appCtx: Context, location: Location) {
            val nowMs = System.currentTimeMillis()
            if (location.time > 0L && nowMs - location.time > 15_000L) {
                return
            }
            if (location.time > 0L && location.time <= lastNativeFixTimeMs) {
                return
            }
            val prevLoc = latestNativeLocation
            if (prevLoc != null &&
                location.time > 0L &&
                prevLoc.time > location.time + 1_500L &&
                location.hasAccuracy() &&
                prevLoc.hasAccuracy() &&
                location.accuracy > prevLoc.accuracy * 2.0f
            ) {
                return
            }
            if (location.time > 0L) {
                lastNativeFixTimeMs = location.time
            }
            latestNativeLocation = location
            publishNativeToOpenLobbiesIfEligible(appCtx, location)
            val payload = mapOf(
                "lat" to location.latitude,
                "lng" to location.longitude,
            )
            val targetChannel = if (isMainEngineAlive) {
                mainMethodChannel ?: backgroundMethodChannel
            } else {
                backgroundMethodChannel ?: mainMethodChannel
            } ?: return
            mainHandler.post {
                try {
                    targetChannel.invokeMethod("onNativeLocationUpdate", payload)
                } catch (_: Throwable) {
                }
            }
        }

        private fun fetchBackgroundLocation(
            appContext: Context,
            result: MethodChannel.Result,
        ) {
            if (!hasAnyLocationPermission(appContext)) {
                result.success(null)
                return
            }
            val cachedNative = latestNativeLocation
            if (cachedNative != null && isLocationFresh(cachedNative, 20_000L)) {
                result.success(mapOf("lat" to cachedNative.latitude, "lng" to cachedNative.longitude))
                return
            }
            val lm = appContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            if (lm == null) {
                result.success(null)
                return
            }

            val providers = selectLocationProviders(lm)
            var bestLast: Location? = null
            for (provider in providers) {
                val loc = try {
                    lm.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    null
                } catch (_: Throwable) {
                    null
                }
                if (loc != null && isLocationFresh(loc, 20_000L)) {
                    if (bestLast == null || loc.time > bestLast.time) {
                        bestLast = loc
                    }
                }
            }
            if (bestLast != null) {
                latestNativeLocation = bestLast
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
                            latestNativeLocation = loc
                            finish(loc)
                        } else if (providers.size > 1 && !completed) {
                            try {
                                LocationManagerCompat.getCurrentLocation(
                                    lm,
                                    providers[1],
                                    cancelSignal,
                                    ContextCompat.getMainExecutor(appContext),
                                    Consumer { fallback ->
                                        if (fallback != null) {
                                            latestNativeLocation = fallback
                                        }
                                        finish(fallback)
                                    },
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

        private fun startOrUpdate(
            context: Context,
            roomCode: String,
            roleLabel: String,
            phaseLabel: String,
            trackGps: Boolean = false,
            liveLobbies: List<LiveLobbyTarget> = emptyList(),
        ) {
            cachedLiveLobbies = liveLobbies
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ACTIVE, true)
                .putString(KEY_ROOM_CODE, roomCode)
                .putString(KEY_ROLE_LABEL, roleLabel)
                .putString(KEY_PHASE_LABEL, phaseLabel)
                .putBoolean(KEY_TRACK_GPS, trackGps)
                .putString(KEY_LIVE_LOBBIES_JSON, encodeTargetsJson(liveLobbies))
                .commit()
            if (!trackGps) {
                latestNativeLocation = null
                lastNativeFixTimeMs = 0L
                runningInstance?.stopContinuousLocationUpdates()
                runningInstance?.releaseWakeLock()
            }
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
            cachedLiveLobbies = emptyList()
            lastNativePublished.clear()
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit()
                .putBoolean(KEY_ACTIVE, false)
                .putBoolean(KEY_TRACK_GPS, false)
                .remove(KEY_LIVE_LOBBIES_JSON)
                .commit()
            latestNativeLocation = null
            lastNativeFixTimeMs = 0L
            lastFgsHasLocation = false
            stopBackgroundEngine()
            try {
                context.stopService(Intent(context, LobbySyncForegroundService::class.java))
            } catch (_: Throwable) {
                // Ignore if already stopped.
            }
        }

        fun stopBackgroundEngine() {
            backgroundMethodChannel = null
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
                registerMethodChannel(appContext, engine, isBackground = true)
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
