import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/geo_models.dart';

/// Snapshot of Android OS permissions & power settings needed for closed-app
/// background GPS tracking and push notifications.
@immutable
class BackgroundLocationReadiness {
  const BackgroundLocationReadiness({
    required this.hasLocationPermission,
    required this.hasBackgroundLocationPermission,
    required this.ignoringBatteryOptimizations,
    required this.locationServiceEnabled,
    required this.foregroundLocationServiceActive,
  });

  final bool hasLocationPermission;
  final bool hasBackgroundLocationPermission;
  final bool ignoringBatteryOptimizations;
  final bool locationServiceEnabled;
  final bool foregroundLocationServiceActive;

  bool get needsLocationService => !locationServiceEnabled;
  bool get needsBackgroundPermission =>
      !hasLocationPermission || !hasBackgroundLocationPermission;
  bool get needsBatteryExemption => !ignoringBatteryOptimizations;

  bool get isFullyReadyForClosedAppGps =>
      locationServiceEnabled &&
      hasLocationPermission &&
      hasBackgroundLocationPermission &&
      ignoringBatteryOptimizations;

  static BackgroundLocationReadiness? fromMap(Map<Object?, Object?>? raw) {
    if (raw == null) return null;
    bool readBool(String key, bool fallback) {
      final v = raw[key];
      return v is bool ? v : fallback;
    }

    return BackgroundLocationReadiness(
      hasLocationPermission: readBool('hasLocationPermission', false),
      hasBackgroundLocationPermission:
          readBool('hasBackgroundLocationPermission', false),
      ignoringBatteryOptimizations:
          readBool('ignoringBatteryOptimizations', false),
      locationServiceEnabled: readBool('locationServiceEnabled', false),
      foregroundLocationServiceActive:
          readBool('foregroundLocationServiceActive', false),
    );
  }
}

/// Identifies an open live lobby whose device GPS should be broadcast natively
/// while open, backgrounded, or closed.
@immutable
class LiveLobbyGpsTarget {
  const LiveLobbyGpsTarget({
    required this.roomCode,
    required this.relayBaseUrl,
    required this.team,
    required this.playerName,
    this.playerId = '',
    this.allowStationaryFallback = true,
  });

  final String roomCode;
  final String relayBaseUrl;
  final String team;
  final String playerName;
  final String playerId;
  final bool allowStationaryFallback;

  Map<String, Object> toMap() => {
        'roomCode': roomCode,
        'relayBaseUrl': relayBaseUrl,
        'team': team,
        'playerName': playerName,
        'playerId': playerId,
        'allowStationaryFallback': allowStationaryFallback,
      };
}

/// Bridges Dart lobby state with the Android [LobbySyncForegroundService]
/// so an active lobby stays connected and delivers push notifications even
/// when the app is backgrounded or closed from Recents.
class BackgroundLobbyService {
  BackgroundLobbyService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.jetlag_app/lobby_sync');
  static final Set<void Function(GeoPoint)> _locationListeners =
      <void Function(GeoPoint)>{};
  static bool _handlerRegistered = false;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void _ensureMethodCallHandler() {
    if (_handlerRegistered || !_isAndroid) return;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onNativeLocationUpdate' && call.arguments is Map) {
          final args = call.arguments as Map<Object?, Object?>;
          final lat = (args['lat'] as num?)?.toDouble();
          final lng = (args['lng'] as num?)?.toDouble();
          if (lat != null && lng != null) {
            final point = GeoPoint(lat, lng);
            for (final listener in List<void Function(GeoPoint)>.from(
              _locationListeners,
            )) {
              listener(point);
            }
          }
        }
      });
      _handlerRegistered = true;
    } catch (_) {
      // Safe no-op in pure Dart unit tests where WidgetsBinding is uninitialized.
    }
  }

  /// Registers a listener for continuous native Android `LocationManager`
  /// updates pushed by [LobbySyncForegroundService].
  static void addLocationUpdateListener(void Function(GeoPoint) listener) {
    _ensureMethodCallHandler();
    _locationListeners.add(listener);
  }

  static void removeLocationUpdateListener(void Function(GeoPoint) listener) {
    _locationListeners.remove(listener);
  }

  static Future<void> startOrUpdate({
    required String roomCode,
    required String roleLabel,
    required String phaseLabel,
    bool trackGps = false,
    List<LiveLobbyGpsTarget> liveLobbies = const [],
  }) async {
    if (!_isAndroid) return;
    _ensureMethodCallHandler();
    try {
      await _channel.invokeMethod<void>('startOrUpdate', {
        'roomCode': roomCode,
        'roleLabel': roleLabel,
        'phaseLabel': phaseLabel,
        'trackGps': trackGps,
        'liveLobbies': liveLobbies.map((t) => t.toMap()).toList(),
      });
    } catch (_) {
      // Safe no-op in headless/test environments without Android platform channels.
    }
  }

  /// Informs [LobbySyncForegroundService] that Dart just published a fresh
  /// GPS update so the native foreground watchdog stays in sync without
  /// issuing duplicate PUT requests.
  static Future<void> markDartLocationPublished({
    required String roomCode,
    required String team,
    required GeoPoint location,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('markDartLocationPublished', {
        'roomCode': roomCode,
        'team': team,
        'lat': location.latitude,
        'lng': location.longitude,
      });
    } catch (_) {
      // Safe no-op in headless/test environments without Android platform channels.
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {
      // Safe no-op in headless/test environments without Android platform channels.
    }
  }

  static Future<bool> consumeLaunchedFromLobbyNotification() async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'consumeLaunchedFromLobbyNotification',
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Launches an external `https://` URL using the host platform browser.
  static Future<bool> openExternalUrl(String url) async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'openUrl',
        {'url': url},
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Fetches a GPS reading directly through the running Android foreground
  /// service's `LocationManager` when no UI Activity is attached.
  static Future<GeoPoint?> getBackgroundLocation() async {
    if (!_isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getBackgroundLocation',
      );
      if (res == null) return null;
      final lat = (res['lat'] as num?)?.toDouble();
      final lng = (res['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) return null;
      return GeoPoint(lat, lng);
    } catch (_) {
      return null;
    }
  }

  /// Queries Android background location permission & battery exemption state.
  /// Returns `null` when unavailable (non-Android, web, or widget tests).
  static Future<BackgroundLocationReadiness?> getBackgroundReadiness() async {
    if (!_isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getBackgroundReadiness',
      );
      return BackgroundLocationReadiness.fromMap(res);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> openAppSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openAppSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openBatterySettings() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openBatterySettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> openLocationSourceSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openLocationSourceSettings') ??
          false;
    } catch (_) {
      return false;
    }
  }
}
