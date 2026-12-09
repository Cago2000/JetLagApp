# Jet Lag: Hide & Seek Companion App

A Flutter mobile companion app (Android & iOS) for playing **Jet Lag: The Game — Hide & Seek** using metric units (`m` / `km`), inspired by the home-game ruleset on [lifack.ch](https://www.lifack.ch/).

Powered by **OpenStreetMap** (`flutter_map`), so **no API key, billing account, or subscription is required**.

## Features

- **Interactive Map Region Elimination**:
  - Draw a custom **Game Area** polygon on the map or pick a quick metric circle (`5 km`, `15 km`, `50 km`).
  - Automatically computes and shades the **eliminated regions** (red) vs. **remaining valid hiding zone** (teal outline, supporting holes and split polygons).
- **Trackable Question Types**:
  - **Radar**: Mark center via GPS or map tap, choose metric presets (`400 m` – `160 km`) or custom radius, and apply **YES (Inside)** or **NO (Outside)**.
  - **Thermometer**: Mark Start (`A`) and End (`B`) via GPS or map tap, check traveled metric distance against preset thresholds, draw the dashed perpendicular bisector, and apply **HOTTER** or **COLDER**.
  - **Measuring**: Mark Seeker position and one or more Landmark pins (rail station, commercial airport, border, coastline, etc.) and apply **CLOSER** or **FURTHER**.
- **Hiding Zone Marker**: Place the Hider's transit station to visualize the `500 m` (Small/Medium) or `1 km` (Large) hiding zone radius.
- **Question Log & Local Persistence**: Toggle questions on/off for what-if analysis, undo, delete, and save/switch multiple games locally.
- **Timers & Card Hand Tracker**: Run stopwatch, Hiding Period timer (`30 / 60 / 180 min` by game scale), Question Response timer (`5 / 10 / 15 / 20 min`), and Hider card/curse tracker.

## Running

```bash
flutter pub get
flutter run
```
