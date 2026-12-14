/// Selectable base "terrain" visualisation drawn on top of the street map.
enum MapTerrainLayer {
  /// Plain OpenStreetMap tiles (default).
  standard('Standard'),

  /// Colour-coded elevation above sea level, built from the game's
  /// [ElevationGrid] (hypsometric tint).
  seaLevel('Sea Level');

  const MapTerrainLayer(this.label);

  final String label;
}
