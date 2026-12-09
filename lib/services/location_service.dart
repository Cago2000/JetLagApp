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

/// Thin wrapper around [Geolocator] for permission checks and GPS readings.
class LocationService {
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
}
