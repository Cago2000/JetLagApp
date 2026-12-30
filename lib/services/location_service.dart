import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../models/geo_models.dart';
import 'background_lobby_service.dart';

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
  /// Minimum movement before publishing a coordinate change over the relay.
  static const int liveDistanceFilterMeters = 5;

  /// Stream distance filter (0 m) so fresh GPS updates refresh local/remote
  /// timestamps every [liveUpdateInterval] regardless of position change.
  static const int streamDistanceFilterMeters = 0;

  /// Minimum time between live GPS updates on Android.
  static const Duration liveUpdateInterval = Duration(seconds: 3);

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

  /// Returns `true` when system location services are enabled and location
  /// permission is already granted without showing a system prompt.
  Future<bool> hasLocationPermission() async {
    try {
      return (await _ensurePermission(requestIfDenied: false)) != null;
    } catch (_) {
      return false;
    }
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

  /// Reads GPS without prompting for permissions (safe for closed-app /
  /// headless background sync), checking Android's continuous native foreground
  /// service LocationManager first before falling back to Geolocator.
  Future<LocationResult> getBackgroundLocation() async {
    if (!await hasLocationPermission()) {
      return const LocationResult.failure('Location permission denied.');
    }
    final nativePoint = await BackgroundLobbyService.getBackgroundLocation();
    if (nativePoint != null) {
      return LocationResult.success(nativePoint);
    }
    return getCurrentLocation();
  }

  /// Starts a continuous GPS stream during an active live game.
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
          distanceFilter: streamDistanceFilterMeters,
          intervalDuration: liveUpdateInterval,
        );
      } else if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        settings = AppleSettings(
          accuracy: LocationAccuracy.high,
          activityType: ActivityType.otherNavigation,
          distanceFilter: streamDistanceFilterMeters,
          pauseLocationUpdatesAutomatically: false,
          showBackgroundLocationIndicator: enableBackground,
          allowBackgroundLocationUpdates: enableBackground,
        );
      } else {
        settings = const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: streamDistanceFilterMeters,
        );
      }

      DateTime? lastFixAt;
      return Geolocator.getPositionStream(locationSettings: settings)
          .where((pos) {
            final ts = pos.timestamp;
            final now = DateTime.now();
            // Reject genuinely stale cached fixes (>60s old) while tolerating
            // modest device-vs-GNSS wall-clock skew that would otherwise drop
            // every live fix on slightly skewed clocks.
            if (now.difference(ts) > const Duration(seconds: 60)) {
              return false;
            }
            if (lastFixAt != null && !ts.isAfter(lastFixAt!)) {
              return false;
            }
            lastFixAt = ts;
            return true;
          })
          .map((pos) => GeoPoint(pos.latitude, pos.longitude));
    } catch (_) {
      return null;
    }
  }
}
