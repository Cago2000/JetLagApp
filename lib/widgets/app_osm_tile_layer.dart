import 'package:flutter_map/flutter_map.dart';
import 'package:material_ui/material_ui.dart';

import '../services/app_tile_provider.dart';

/// Shared OpenStreetMap [TileLayer] backed by [AppMapCachingProvider.shared].
///
/// Owns a per-mount [TileProvider] instance so parent rebuilds reuse the same
/// HTTP client while unmounting cleanly disposes in-flight requests.
class AppOsmTileLayer extends StatefulWidget {
  const AppOsmTileLayer({
    super.key,
    this.cachingProvider,
  });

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
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: AppMapCachingProvider.osmUrlTemplate,
      userAgentPackageName: AppMapCachingProvider.userAgentPackageName,
      tileProvider: _tileProvider,
    );
  }
}
