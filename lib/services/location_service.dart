import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../models/geo_models.dart';

/// Result of attempting to retrieve the device's GPS coordinates.
class LocationResult {
  const LocationResult.success(this.point) : errorMessage = null;
  const LocationResult.failure(this.errorMessage) : point = null;

  final GeoPoint? point;
  final String? errorMessage;

  bool get isSuccess => point != null;
}

/// Thin wrapper around [Geolocator] for permission checks, one-shot GPS readings,
/// and live background/foreground game-session GPS streams on Android & iOS.
class LocationService {
  Future<LocationPermission?> _ensurePermission({
    bool requestIfDenied = true,
  }) async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return null;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && requestIfDenied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      return null;
    }
    return permission;
  }

  Future<LocationResult> getCurrentLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const LocationResult.failure(
          'Location services are disabled. Enable GPS in system settings.',
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          return const LocationResult.failure('Location permission denied.');
        }
      }

      if (permission == LocationPermission.deniedForever) {
        return const LocationResult.failure(
          'Location permission is permanently denied in settings.',
        );
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      return LocationResult.success(
        GeoPoint(position.latitude, position.longitude),
      );
    } catch (e) {
      return LocationResult.failure('Could not read GPS location: $e');
    }
  }

  /// Starts a continuous GPS stream configured to stay alive while the phone is
  /// locked in a pocket during an active live game:
  /// - Android: runs a foreground service (`foregroundServiceType="location"`)
  ///   with a persistent notification and wake lock (works with "While using
  ///   the app" permission when started while the app is open).
  /// - iOS: enables background location updates with the blue status indicator
  ///   (works with "While Using the App" or "Always" permission).
  ///
  /// Returns `null` if location services or permissions are unavailable.
  Future<Stream<GeoPoint>?> watchPositionStream({
    bool enableBackground = true,
    bool requestPermissionIfDenied = false,
  }) async {
    try {
      final permission = await _ensurePermission(
        requestIfDenied: requestPermissionIfDenied,
      );
      if (permission == null) return null;

      final LocationSettings settings;
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        settings = AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 15,
          intervalDuration: const Duration(seconds: 15),
          foregroundNotificationConfig: enableBackground
              ? const ForegroundNotificationConfig(
                  notificationTitle: 'Jet Lag: Live Game Active',
                  notificationText:
                      'Keeping GPS and live questions synced while screen is off',
                  notificationChannelName: 'Live Game Tracking',
                  enableWakeLock: true,
                  setOngoing: true,
                )
              : null,
        );
      } else if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        settings = AppleSettings(
          accuracy: LocationAccuracy.high,
          activityType: ActivityType.otherNavigation,
          distanceFilter: 15,
          pauseLocationUpdatesAutomatically: false,
          showBackgroundLocationIndicator: enableBackground,
          allowBackgroundLocationUpdates: enableBackground,
        );
      } else {
        settings = const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 15,
        );
      }

      return Geolocator.getPositionStream(locationSettings: settings).map(
        (pos) => GeoPoint(pos.latitude, pos.longitude),
      );
    } catch (_) {
      return null;
    }
  }
}
