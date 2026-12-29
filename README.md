# Jet Lag: Hide & Seek Companion App

A Flutter mobile companion app (Android & iOS) for playing **Jet Lag: The Game — Hide & Seek** using metric units (`m` / `km`), inspired by the home-game ruleset on [lifack.ch](https://www.lifack.ch/).

Powered by **OpenStreetMap** (`flutter_map`), **AWS Open Elevation Tiles (Terrarium)**, and **Firebase Realtime Database** live sync.

## Features

- **Multiplayer Lobby & Live Sync (Firebase RTDB)**:
  - Host or join rooms using a 4-digit room code or invite QR/link with real-time Server-Sent Events (SSE) streaming and automatic fallback.
  - Team rosters with **Hider** / **Seeker** roles, lead Hider zone selection, late-joiner support (name editable until a player finishes their first round), and round-over team rotation.
  - Background/foreground GPS tracking and automatic answer evaluation (respecting Seeker privacy until answers are revealed).
  - Persistent ongoing push notifications with interactive quick actions (**Send Answer**, **Wait**, **Veto**, **Randomize**), plus in-app popups for incoming questions, answers, vetoed/randomized replacements, and curses.

- **Unified Game Setup & Region Data Caching**:
  - Search and combine **City / Region boundaries**, draw a custom polygon, or pick a metric radius circle.
  - Single-button **Load Region Data** loader with per-aspect toggles, live progress indicator, and missing-only retry:
    - **Train Stations** (heavy rail) and **Subway & Light Rail** as separate toggleable items that count together as the active station list.
    - **Districts** (for District Matching).
    - **Landmarks & Terrain**: Airports, Parks, Mountains/Peaks, Hospitals, Museums, Libraries, Movie Theaters, Zoos, Aquariums, Amusement Parks, **Coastline / Major Body of Water**, and **Sea Level** (Terrarium ~10 m elevation tiles with smoothed Marching Squares contours).
  - Game sizes (**Small**, **Medium**, **Large**, **Custom**) with customizable hiding timer, hiding zone radius, and per-question toggles.

- **Interactive Map Region Elimination**:
  - Automatically computes and shades **eliminated regions** vs. **remaining valid hiding zone** (supporting holes, split polygons, and open water polylines).
  - Marks valid vs. eliminated transit stations using **hiding-zone circle overlap** (stations outside the remaining boundary stay possible if their hiding zone still overlaps).
  - Includes north-pointing compass, live GPS centering, layer toggles, and Endgame station zone mode for Seekers.

- **Question Types**:
  - **Radar**: Preset radii (`400 m` – `160 km`) or custom radius (`YES` / `NO`).
  - **Thermometer**: Start (`A`) and End (`B`) via GPS or map tap, perpendicular bisector clipping (`HOTTER` / `COLDER`). *(Cannot be randomized.)*
  - **Measuring**: Distance comparisons against loaded landmarks, **City Border**, **Coastline / Major Body of Water** (lakes, major rivers, coastlines), and **Sea Level** (`LOWER` / `HIGHER`).
  - **Matching**: Nearest landmark, **City / District**, **Commercial Airport**, and **Station Name Length** (`SAME` / `DIFFERENT`).
  - **Tentacles**: Nearest in-range landmark within category radius (greys out unloaded or out-of-range categories).
  - **Photo**: Guided photo question prompts with response timer limits.

- **Timers, Powerups & Curses**:
  - Hiding Period timer, Question Response timer, and Round stopwatch.
  - **Veto** and **Randomize** powerup token tracking and two-step confirmations.
  - **Curse** cards synced live to Seekers with push notifications and in-app popups.

- **Themes & UI**:
  - Supports Light, Dark, and **Jet Lag** dark-blue HUD themes.

## Development

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

## Credits

- **Jet Lag: The Game** — Created the Hide + Seek game concept and rules that inspired this unofficial fan-made companion app.
- **OpenStreetMap Contributors** — Map data, transit stations, districts, and landmarks (`© OpenStreetMap contributors`, ODbL), along with Nominatim, Overpass API, and AWS Open Elevation Tiles (Terrarium).
- **Testers** — Marlon and Tim.
- **Developer** — [Cago2000](https://github.com/Cago2000/JetLagApp).

## License

Copyright (C) 2026 Cago2000.

This project is licensed under the **GNU General Public License v3.0** — see the [LICENSE](LICENSE) file for details.
