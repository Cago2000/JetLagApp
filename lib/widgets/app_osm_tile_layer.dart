import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../services/app_tile_provider.dart';

/// Safe single-world zoom and camera limits shared across all [FlutterMap]
/// screens so users cannot zoom out past one Earth (which duplicates tiles
/// horizontally and stresses Web Mercator projection) or pan past the poles.
const double kAppMapMinZoom = 3.0;
const double kAppMapMaxZoom = 19.0;
final LatLngBounds kAppMapWorldBounds = LatLngBounds(
  const LatLng(-85.0, -180.0),
  const LatLng(85.0, 180.0),
);
final CameraConstraint kAppMapCameraConstraint = CameraConstraint.contain(
  bounds: kAppMapWorldBounds,
);

/// Shared raster [TileLayer] backed by [AppMapCachingProvider.shared].
///
/// Defaults to OpenStreetMap standard tiles and also supports alternative
/// tile templates such as Esri World Imagery satellite tiles.
/// Owns a per-mount [TileProvider] instance so parent rebuilds reuse the same
/// HTTP client while unmounting cleanly disposes in-flight requests.
class AppOsmTileLayer extends StatefulWidget {
  const AppOsmTileLayer({
    super.key,
    this.urlTemplate = AppMapCachingProvider.osmUrlTemplate,
    this.maxNativeZoom = 19,
    this.cachingProvider,
  });

  final String urlTemplate;
  final int maxNativeZoom;
  final MapCachingProvider? cachingProvider;

  @override
  State<AppOsmTileLayer> createState() => _AppOsmTileLayerState();
}

class _AppOsmTileLayerState extends State<AppOsmTileLayer> {
  late TileProvider _tileProvider;

  @override
  void initState() {
    super.initState();
    _tileProvider = createAppMapTileProvider(
      cachingProvider: widget.cachingProvider,
    );
  }

  @override
  void didUpdateWidget(covariant AppOsmTileLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cachingProvider != widget.cachingProvider) {
      _tileProvider.dispose();
      _tileProvider = createAppMapTileProvider(
        cachingProvider: widget.cachingProvider,
      );
    }
  }

  @override
  void dispose() {
    _tileProvider.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: widget.urlTemplate,
      maxNativeZoom: widget.maxNativeZoom,
      tileBounds: kAppMapWorldBounds,
      userAgentPackageName: AppMapCachingProvider.userAgentPackageName,
      tileProvider: _tileProvider,
    );
  }
}
