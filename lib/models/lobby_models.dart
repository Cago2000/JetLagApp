import '../geometry/map_geometry_engine.dart';
import 'geo_models.dart';
import 'question_models.dart';

enum PlayerRole {
  seeker('Seeker'),
  hider('Hider');

  const PlayerRole(this.label);
  final String label;
}

/// A player connected to a multiplayer lobby room.
class LobbyPlayer {
  const LobbyPlayer({
    required this.id,
    required this.name,
    required this.role,
    this.isHost = false,
    this.joinedAtEpochMs = 0,
    this.updatedAtEpochMs = 0,
    this.hasGps = false,
  });

  final String id;
  final String name;
  final PlayerRole role;
  final bool isHost;
  final int joinedAtEpochMs;
  final int updatedAtEpochMs;
  final bool hasGps;

  String get displayName =>
      name.trim().isEmpty ? (isHost ? 'Host' : 'Player') : name.trim();

  LobbyPlayer copyWith({
    String? name,
    PlayerRole? role,
    bool? isHost,
    int? joinedAtEpochMs,
    int? updatedAtEpochMs,
    bool? hasGps,
  }) =>
      LobbyPlayer(
        id: id,
        name: name ?? this.name,
        role: role ?? this.role,
        isHost: isHost ?? this.isHost,
        joinedAtEpochMs: joinedAtEpochMs ?? this.joinedAtEpochMs,
        updatedAtEpochMs: updatedAtEpochMs ?? this.updatedAtEpochMs,
        hasGps: hasGps ?? this.hasGps,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'role': role.name,
        'isHost': isHost,
        'joinedAtEpochMs': joinedAtEpochMs,
        'updatedAtEpochMs': updatedAtEpochMs,
        'hasGps': hasGps,
      };

  factory LobbyPlayer.fromJson(Map<String, dynamic> json) => LobbyPlayer(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'Player',
        role: PlayerRole.values.firstWhere(
          (r) => r.name == json['role'],
          orElse: () => PlayerRole.seeker,
        ),
        isHost: json['isHost'] as bool? ?? false,
        joinedAtEpochMs: (json['joinedAtEpochMs'] as num?)?.toInt() ?? 0,
        updatedAtEpochMs: (json['updatedAtEpochMs'] as num?)?.toInt() ?? 0,
        hasGps: json['hasGps'] as bool? ?? false,
      );
}

/// Live or simulated GPS fix for either the Seekers or Hiders group.
class GroupGpsReading {
  const GroupGpsReading({
    required this.location,
    required this.updatedAt,
    this.updatedBy = '',
    this.senderId = '',
  });

  final GeoPoint location;
  final DateTime updatedAt;
  final String updatedBy;
  final String senderId;

  Map<String, dynamic> toJson() => {
        'location': location.toJson(),
        'updatedAt': updatedAt.toIso8601String(),
        'updatedBy': updatedBy,
        if (senderId.isNotEmpty) 'senderId': senderId,
      };

  factory GroupGpsReading.fromJson(Map<String, dynamic> json) =>
      GroupGpsReading(
        location: GeoPoint.fromJson(json['location'] as Map<String, dynamic>),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.now(),
        updatedBy: json['updatedBy'] as String? ?? '',
        senderId: json['senderId'] as String? ?? '',
      );
}

/// Lobby configuration, player roster, and live 2-group GPS state for a game.
class GameLobbyState {
  const GameLobbyState({
    this.enabled = false,
    this.isHost = false,
    this.roomCode = '',
    this.localPlayerId = '',
    this.playerName = 'Player',
    this.relayBaseUrl = defaultRelayBaseUrl,
    this.liveSyncEnabled = false,
    this.autoAnswerEnabled = true,
    this.hideHiderPinFromSeeker = true,
    this.debugModeEnabled = false,
    this.gpsSharingEnabled = false,
    this.gpsSharingOptedOut = false,
    this.joinedMidRound = false,
    this.lastSetupSyncedAtMs,
    this.seekerGroupGps,
    this.hiderGroupGps,
    this.players = const [],
  });

  static const String defaultRelayBaseUrl = String.fromEnvironment(
    'FIREBASE_DB_URL',
    defaultValue: '',
  );
  static const String legacyNtfyRelayBaseUrl = 'https://ntfy.sh';

  final bool enabled;
  final bool isHost;
  final String roomCode;
  final String localPlayerId;
  final String playerName;
  final String relayBaseUrl;
  final bool liveSyncEnabled;
  final bool autoAnswerEnabled;
  final bool hideHiderPinFromSeeker;
  final bool debugModeEnabled;
  final bool gpsSharingEnabled;
  final bool gpsSharingOptedOut;
  final bool joinedMidRound;
  final int? lastSetupSyncedAtMs;
  final GroupGpsReading? seekerGroupGps;
  final GroupGpsReading? hiderGroupGps;
  final List<LobbyPlayer> players;

  List<LobbyPlayer> get hiderPlayers =>
      players.where((p) => p.role == PlayerRole.hider).toList();

  List<LobbyPlayer> get seekerPlayers =>
      players.where((p) => p.role == PlayerRole.seeker).toList();

  /// The first player in the Hider Team list, responsible for picking the Hiding Zone.
  LobbyPlayer? get leadHider =>
      hiderPlayers.isEmpty ? null : hiderPlayers.first;

  bool isLeadHider(String playerId) =>
      playerId.isNotEmpty && leadHider?.id == playerId;

  /// Elects the next host deterministically from [players] by selecting the
  /// player who has been in the lobby the longest (earliest positive
  /// [LobbyPlayer.joinedAtEpochMs], with deterministic ID tie-breaking).
  static LobbyPlayer? electHostPlayer(List<LobbyPlayer> players) {
    final candidates = players.where((p) => p.id.isNotEmpty).toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final aHasTs = a.joinedAtEpochMs > 0;
      final bHasTs = b.joinedAtEpochMs > 0;
      if (aHasTs != bHasTs) return aHasTs ? -1 : 1;
      final joinedCmp = a.joinedAtEpochMs.compareTo(b.joinedAtEpochMs);
      if (joinedCmp != 0) return joinedCmp;
      return a.id.compareTo(b.id);
    });
    return candidates.first;
  }

  /// Rotates teams round-robin while preserving the current Hider team size.
  /// Previous Hiders move to the back of the queue and the next players in
  /// order become the new Hider team (with index 0 as the new Lead Hider).
  static List<LobbyPlayer> rotateTeamsRoundRobin(List<LobbyPlayer> players) {
    if (players.isEmpty) return const [];
    final hiders = players.where((p) => p.role == PlayerRole.hider).toList();
    final seekers = players.where((p) => p.role == PlayerRole.seeker).toList();

    if (hiders.isEmpty) {
      return [
        players.first.copyWith(role: PlayerRole.hider),
        for (final p in players.skip(1)) p.copyWith(role: PlayerRole.seeker),
      ];
    }
    if (seekers.isEmpty) {
      return [...hiders.skip(1), hiders.first];
    }

    final hiderCount = hiders.length;
    final rotatedQueue = [...seekers, ...hiders];
    return [
      for (var i = 0; i < rotatedQueue.length; i++)
        rotatedQueue[i].copyWith(
          role: i < hiderCount ? PlayerRole.hider : PlayerRole.seeker,
        ),
    ];
  }

  GameLobbyState copyWith({
    bool? enabled,
    bool? isHost,
    String? roomCode,
    String? localPlayerId,
    String? playerName,
    String? relayBaseUrl,
    bool? liveSyncEnabled,
    bool? autoAnswerEnabled,
    bool? hideHiderPinFromSeeker,
    bool? debugModeEnabled,
    bool? gpsSharingEnabled,
    bool? gpsSharingOptedOut,
    bool? joinedMidRound,
    int? lastSetupSyncedAtMs,
    bool clearLastSetupSyncedAtMs = false,
    GroupGpsReading? seekerGroupGps,
    bool clearSeekerGps = false,
    GroupGpsReading? hiderGroupGps,
    bool clearHiderGps = false,
    List<LobbyPlayer>? players,
  }) =>
      GameLobbyState(
        enabled: enabled ?? this.enabled,
        isHost: isHost ?? this.isHost,
        roomCode: roomCode ?? this.roomCode,
        localPlayerId: localPlayerId ?? this.localPlayerId,
        playerName: playerName ?? this.playerName,
        relayBaseUrl: relayBaseUrl ?? this.relayBaseUrl,
        liveSyncEnabled: liveSyncEnabled ?? this.liveSyncEnabled,
        autoAnswerEnabled: autoAnswerEnabled ?? this.autoAnswerEnabled,
        hideHiderPinFromSeeker:
            hideHiderPinFromSeeker ?? this.hideHiderPinFromSeeker,
        debugModeEnabled: debugModeEnabled ?? this.debugModeEnabled,
        gpsSharingEnabled: gpsSharingEnabled ?? this.gpsSharingEnabled,
        gpsSharingOptedOut: gpsSharingOptedOut ?? this.gpsSharingOptedOut,
        joinedMidRound: joinedMidRound ?? this.joinedMidRound,
        lastSetupSyncedAtMs: clearLastSetupSyncedAtMs
            ? null
            : (lastSetupSyncedAtMs ?? this.lastSetupSyncedAtMs),
        seekerGroupGps:
            clearSeekerGps ? null : (seekerGroupGps ?? this.seekerGroupGps),
        hiderGroupGps:
            clearHiderGps ? null : (hiderGroupGps ?? this.hiderGroupGps),
        players: players ?? this.players,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'isHost': isHost,
        'roomCode': roomCode,
        'localPlayerId': localPlayerId,
        'playerName': playerName,
        'relayBaseUrl': relayBaseUrl,
        'liveSyncEnabled': liveSyncEnabled,
        'autoAnswerEnabled': autoAnswerEnabled,
        'hideHiderPinFromSeeker': hideHiderPinFromSeeker,
        'debugModeEnabled': debugModeEnabled,
        if (gpsSharingEnabled) 'gpsSharingEnabled': true,
        if (gpsSharingOptedOut) 'gpsSharingOptedOut': true,
        if (joinedMidRound) 'joinedMidRound': true,
        if (lastSetupSyncedAtMs != null)
          'lastSetupSyncedAtMs': lastSetupSyncedAtMs,
        'seekerGroupGps': seekerGroupGps?.toJson(),
        'hiderGroupGps': hiderGroupGps?.toJson(),
        'players': players.map((p) => p.toJson()).toList(),
      };

  factory GameLobbyState.fromJson(Map<String, dynamic> json) {
    var parsedRoomCode = (json['roomCode'] as String? ?? '').trim().toUpperCase();
    if (parsedRoomCode.startsWith('JET-')) {
      parsedRoomCode = parsedRoomCode.substring(4).trim();
    }
    return GameLobbyState(
        enabled: json['enabled'] as bool? ?? false,
        isHost: json['isHost'] as bool? ?? false,
        roomCode: parsedRoomCode,
        localPlayerId: json['localPlayerId'] as String? ?? '',
        playerName: json['playerName'] as String? ?? 'Player',
        relayBaseUrl:
            json['relayBaseUrl'] as String? ?? defaultRelayBaseUrl,
        liveSyncEnabled: json['liveSyncEnabled'] as bool? ?? false,
        autoAnswerEnabled: json['autoAnswerEnabled'] as bool? ?? true,
        hideHiderPinFromSeeker:
            json['hideHiderPinFromSeeker'] as bool? ?? true,
        debugModeEnabled: json['debugModeEnabled'] as bool? ?? false,
        gpsSharingEnabled: json['gpsSharingEnabled'] as bool? ?? false,
        gpsSharingOptedOut: json['gpsSharingOptedOut'] as bool? ?? false,
        joinedMidRound: json['joinedMidRound'] as bool? ?? false,
        lastSetupSyncedAtMs: (json['lastSetupSyncedAtMs'] as num?)?.toInt(),
        seekerGroupGps: json['seekerGroupGps'] != null
            ? GroupGpsReading.fromJson(
                json['seekerGroupGps'] as Map<String, dynamic>,
              )
            : null,
        hiderGroupGps: json['hiderGroupGps'] != null
            ? GroupGpsReading.fromJson(
                json['hiderGroupGps'] as Map<String, dynamic>,
              )
            : null,
        players: (json['players'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LobbyPlayer.fromJson)
            .where((p) => p.id.isNotEmpty)
            .toList(),
      );
  }
}

/// Evaluates Jet Lag investigation questions using live Seeker & Hider GPS coordinates.
class AutoAnswerEngine {
  /// Evaluates Radar: true if Hider is within [radiusMeters] of [center].
  static ({bool isHit, double distanceMeters}) evaluateRadar({
    required GeoPoint center,
    required double radiusMeters,
    required GeoPoint hiderPosition,
  }) {
    final dist = GeoMath.haversineMeters(center, hiderPosition);
    return (isHit: dist <= radiusMeters, distanceMeters: dist);
  }

  /// Evaluates Thermometer: true (Hotter) if Hider is closer to [end] than [start].
  static ({
    bool isHotter,
    double startDistanceMeters,
    double endDistanceMeters,
  }) evaluateThermometer({
    required GeoPoint start,
    required GeoPoint end,
    required GeoPoint hiderPosition,
  }) {
    final startDist = GeoMath.haversineMeters(start, hiderPosition);
    final endDist = GeoMath.haversineMeters(end, hiderPosition);
    return (
      isHotter: endDist < startDist,
      startDistanceMeters: startDist,
      endDistanceMeters: endDist,
    );
  }

  /// Evaluates Measuring: true (Closer) if Hider's distance to sea level,
  /// nearest landmark, city border, or major body of water is strictly less than Seeker's.
  static ({
    bool isCloser,
    double seekerMinMeters,
    double hiderMinMeters,
  })? evaluateMeasuring({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required List<GeoPoint> landmarks,
    List<List<GeoPoint>> borderPolygons = const [],
    List<List<GeoPoint>> waterPolylines = const [],
    double? seekerElevationMeters,
    double? hiderElevationMeters,
    ElevationGrid? elevationGrid,
  }) {
    if (seekerElevationMeters != null ||
        hiderElevationMeters != null ||
        elevationGrid != null) {
      final sElev =
          seekerElevationMeters ?? elevationGrid?.sampleMeters(seekerPosition);
      final hElev =
          hiderElevationMeters ?? elevationGrid?.sampleMeters(hiderPosition);
      if (sElev == null || hElev == null) return null;
      return (
        isCloser: hElev < sElev,
        seekerMinMeters: sElev,
        hiderMinMeters: hElev,
      );
    }
    if (borderPolygons.isNotEmpty) {
      final seekerNearest = GeoMath.nearestPointOnPolygonsBoundary(
        seekerPosition,
        borderPolygons,
      );
      final hiderNearest = GeoMath.nearestPointOnPolygonsBoundary(
        hiderPosition,
        borderPolygons,
      );
      if (seekerNearest == null || hiderNearest == null) return null;
      return (
        isCloser: hiderNearest.distanceMeters < seekerNearest.distanceMeters,
        seekerMinMeters: seekerNearest.distanceMeters,
        hiderMinMeters: hiderNearest.distanceMeters,
      );
    }
    if (waterPolylines.isNotEmpty) {
      final seekerNearest = GeoMath.nearestPointOnPolylines(
        seekerPosition,
        waterPolylines,
        closed: false,
      );
      final hiderNearest = GeoMath.nearestPointOnPolylines(
        hiderPosition,
        waterPolylines,
        closed: false,
      );
      if (seekerNearest == null || hiderNearest == null) return null;
      return (
        isCloser: hiderNearest.distanceMeters < seekerNearest.distanceMeters,
        seekerMinMeters: seekerNearest.distanceMeters,
        hiderMinMeters: hiderNearest.distanceMeters,
      );
    }
    if (landmarks.isEmpty) return null;
    var seekerMin = double.infinity;
    var hiderMin = double.infinity;
    for (final landmark in landmarks) {
      final sd = GeoMath.haversineMeters(seekerPosition, landmark);
      final hd = GeoMath.haversineMeters(hiderPosition, landmark);
      if (sd < seekerMin) seekerMin = sd;
      if (hd < hiderMin) hiderMin = hd;
    }
    if (!seekerMin.isFinite || !hiderMin.isFinite) return null;
    return (
      isCloser: hiderMin < seekerMin,
      seekerMinMeters: seekerMin,
      hiderMinMeters: hiderMin,
    );
  }

  /// Evaluates Matching (Landmarks): true (Same) if Hider's nearest landmark
  /// is the same landmark as Seeker's nearest landmark.
  static ({
    bool isSame,
    int seekerNearestIndex,
    int hiderNearestIndex,
    double seekerMinMeters,
    double hiderMinMeters,
  })? evaluateMatchingLandmark({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required List<GeoPoint> landmarks,
  }) {
    if (landmarks.isEmpty) return null;
    var seekerIdx = 0;
    var hiderIdx = 0;
    var seekerMin = double.infinity;
    var hiderMin = double.infinity;
    for (var i = 0; i < landmarks.length; i++) {
      final sd = GeoMath.haversineMeters(seekerPosition, landmarks[i]);
      final hd = GeoMath.haversineMeters(hiderPosition, landmarks[i]);
      if (sd < seekerMin) {
        seekerMin = sd;
        seekerIdx = i;
      }
      if (hd < hiderMin) {
        hiderMin = hd;
        hiderIdx = i;
      }
    }
    if (!seekerMin.isFinite || !hiderMin.isFinite) return null;
    return (
      isSame: seekerIdx == hiderIdx,
      seekerNearestIndex: seekerIdx,
      hiderNearestIndex: hiderIdx,
      seekerMinMeters: seekerMin,
      hiderMinMeters: hiderMin,
    );
  }

  /// Evaluates Matching (District): true (Same) if Hider lies inside the same
  /// [DistrictBoundary] as Seeker.
  static ({
    bool isSame,
    DistrictBoundary seekerDistrict,
    DistrictBoundary? hiderDistrict,
  })? evaluateMatchingDistrict({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required List<DistrictBoundary> districts,
    DistrictBoundary? overrideSeekerDistrict,
  }) {
    double approxRingAreaSqDeg(List<GeoPoint> ring) {
      var sum = 0.0;
      for (var i = 0; i < ring.length; i++) {
        final a = ring[i];
        final b = ring[(i + 1) % ring.length];
        sum += a.longitude * b.latitude - b.longitude * a.latitude;
      }
      return sum.abs() * 0.5;
    }

    DistrictBoundary? findFor(GeoPoint p) {
      DistrictBoundary? best;
      var bestArea = double.infinity;
      for (final d in districts) {
        if (d.points.length >= 3 &&
            MapGeometryEngine.isPointInRing(p, d.points)) {
          final area = approxRingAreaSqDeg(d.points);
          if (best == null || area < bestArea) {
            best = d;
            bestArea = area;
          }
        }
      }
      return best;
    }

    final seekerDistrict = overrideSeekerDistrict ?? findFor(seekerPosition);
    if (seekerDistrict == null) return null;
    final hiderDistrict = findFor(hiderPosition);
    final isSame = hiderDistrict != null
        ? (hiderDistrict.id == seekerDistrict.id ||
            hiderDistrict.name.toLowerCase() ==
                seekerDistrict.name.toLowerCase())
        : MapGeometryEngine.isPointInRing(
            hiderPosition,
            seekerDistrict.points,
          );
    return (
      isSame: isSame,
      seekerDistrict: seekerDistrict,
      hiderDistrict: hiderDistrict,
    );
  }

  /// Evaluates Matching (Station Name Length): true (Same) if Hider's nearest
  /// station has the same character length as Seeker's nearest station.
  static ({
    bool isSame,
    int seekerNearestIndex,
    int hiderNearestIndex,
    String seekerStationName,
    String hiderStationName,
    int seekerLength,
    int hiderLength,
    double seekerMinMeters,
    double hiderMinMeters,
  })? evaluateMatchingStationNameLength({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required List<GeoPoint> stationLocations,
    required List<String> stationNames,
    String? hiderStationNameOverride,
    GeoPoint? hiderStationLocationOverride,
  }) {
    if (stationLocations.isEmpty ||
        stationLocations.length != stationNames.length) {
      return null;
    }
    final nearest = evaluateMatchingLandmark(
      seekerPosition: seekerPosition,
      hiderPosition: hiderPosition,
      landmarks: stationLocations,
    );
    if (nearest == null) return null;
    final seekerName = stationNames[nearest.seekerNearestIndex];
    final overrideName = hiderStationNameOverride?.trim() ?? '';
    var hiderIndex = nearest.hiderNearestIndex;
    var hiderDist = nearest.hiderMinMeters;
    var matchedOverrideLocation = false;
    if (hiderStationLocationOverride != null) {
      hiderDist = GeoMath.haversineMeters(
        hiderPosition,
        hiderStationLocationOverride,
      );
      var bestIdx = -1;
      var bestDist = double.infinity;
      for (var i = 0; i < stationLocations.length; i++) {
        final d = GeoMath.haversineMeters(
          stationLocations[i],
          hiderStationLocationOverride,
        );
        if (d < bestDist) {
          bestDist = d;
          bestIdx = i;
        }
      }
      if (bestIdx >= 0 && bestDist < 25.0) {
        hiderIndex = bestIdx;
        matchedOverrideLocation = true;
      }
    }
    final hiderName = overrideName.isNotEmpty
        ? overrideName
        : stationNames[matchedOverrideLocation ? hiderIndex : nearest.hiderNearestIndex];
    final seekerLen = MatchingQuestion.stationNameLength(seekerName);
    final hiderLen = MatchingQuestion.stationNameLength(hiderName);
    return (
      isSame: seekerLen == hiderLen,
      seekerNearestIndex: nearest.seekerNearestIndex,
      hiderNearestIndex: hiderIndex,
      seekerStationName: seekerName,
      hiderStationName: hiderName,
      seekerLength: seekerLen,
      hiderLength: hiderLen,
      seekerMinMeters: nearest.seekerMinMeters,
      hiderMinMeters: hiderDist,
    );
  }

  /// Evaluates Tentacles:
  /// - If Hider is outside [radiusMeters] of [seekerPosition] (or no in-range
  ///   candidates exist), returns `isInRange: false` (`"Not in range"`).
  /// - Otherwise returns the in-range candidate closest to [hiderPosition].
  static ({
    bool isInRange,
    int? matchedIndex,
    String? matchedName,
    double seekerToHiderMeters,
    double? hiderToMatchedMeters,
  }) evaluateTentacles({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required double radiusMeters,
    required List<GeoPoint> candidateLocations,
    required List<String> candidateNames,
  }) {
    final distToHider = GeoMath.haversineMeters(seekerPosition, hiderPosition);
    if (distToHider > radiusMeters ||
        candidateLocations.isEmpty ||
        candidateLocations.length != candidateNames.length) {
      return (
        isInRange: false,
        matchedIndex: null,
        matchedName: null,
        seekerToHiderMeters: distToHider,
        hiderToMatchedMeters: null,
      );
    }
    var bestIdx = 0;
    var bestDist =
        GeoMath.haversineMeters(hiderPosition, candidateLocations.first);
    for (var i = 1; i < candidateLocations.length; i++) {
      final d = GeoMath.haversineMeters(hiderPosition, candidateLocations[i]);
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return (
      isInRange: true,
      matchedIndex: bestIdx,
      matchedName: candidateNames[bestIdx],
      seekerToHiderMeters: distToHider,
      hiderToMatchedMeters: bestDist,
    );
  }
}
