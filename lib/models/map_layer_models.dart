/// Selectable base "terrain" visualisation drawn on the map.
enum MapTerrainLayer {
  /// Plain OpenStreetMap tiles (default).
  standard('Standard'),

  /// High-resolution Esri World Imagery satellite tiles.
  satellite('Satellite'),

  /// Clean street-free map showing only district borders on a neutral canvas.
  simple('Simple'),

  /// Colour-coded elevation above sea level, built from the game's
  /// [ElevationGrid] (hypsometric tint).
  seaLevel('Sea Level');

  const MapTerrainLayer(this.label);

  final String label;
}
