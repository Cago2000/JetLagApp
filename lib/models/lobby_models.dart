import 'geo_models.dart';

/// Live or simulated GPS fix for either the Seekers or Hiders group.
class GroupGpsReading {
  const GroupGpsReading({
    required this.location,
    required this.updatedAt,
    this.updatedBy = '',
  });

  final GeoPoint location;
  final DateTime updatedAt;
  final String updatedBy;

  Map<String, dynamic> toJson() => {
        'location': location.toJson(),
        'updatedAt': updatedAt.toIso8601String(),
        'updatedBy': updatedBy,
      };

  factory GroupGpsReading.fromJson(Map<String, dynamic> json) =>
      GroupGpsReading(
        location: GeoPoint.fromJson(json['location'] as Map<String, dynamic>),
        updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
            DateTime.now(),
        updatedBy: json['updatedBy'] as String? ?? '',
      );
}

/// Lobby configuration and live 2-group GPS state for a game.
class GameLobbyState {
  const GameLobbyState({
    this.enabled = false,
    this.isHost = false,
    this.roomCode = '',
    this.playerName = 'Player',
    this.relayBaseUrl = defaultRelayBaseUrl,
    this.liveSyncEnabled = false,
    this.autoAnswerEnabled = true,
    this.hideHiderPinFromSeeker = true,
    this.seekerGroupGps,
    this.hiderGroupGps,
  });

  static const String defaultRelayBaseUrl = 'https://ntfy.sh';

  final bool enabled;
  final bool isHost;
  final String roomCode;
  final String playerName;
  final String relayBaseUrl;
  final bool liveSyncEnabled;
  final bool autoAnswerEnabled;
  final bool hideHiderPinFromSeeker;
  final GroupGpsReading? seekerGroupGps;
  final GroupGpsReading? hiderGroupGps;

  bool get canAutoAnswer =>
      enabled &&
      autoAnswerEnabled &&
      seekerGroupGps != null &&
      hiderGroupGps != null;

  GameLobbyState copyWith({
    bool? enabled,
    bool? isHost,
    String? roomCode,
    String? playerName,
    String? relayBaseUrl,
    bool? liveSyncEnabled,
    bool? autoAnswerEnabled,
    bool? hideHiderPinFromSeeker,
    GroupGpsReading? seekerGroupGps,
    bool clearSeekerGps = false,
    GroupGpsReading? hiderGroupGps,
    bool clearHiderGps = false,
  }) =>
      GameLobbyState(
        enabled: enabled ?? this.enabled,
        isHost: isHost ?? this.isHost,
        roomCode: roomCode ?? this.roomCode,
        playerName: playerName ?? this.playerName,
        relayBaseUrl: relayBaseUrl ?? this.relayBaseUrl,
        liveSyncEnabled: liveSyncEnabled ?? this.liveSyncEnabled,
        autoAnswerEnabled: autoAnswerEnabled ?? this.autoAnswerEnabled,
        hideHiderPinFromSeeker:
            hideHiderPinFromSeeker ?? this.hideHiderPinFromSeeker,
        seekerGroupGps:
            clearSeekerGps ? null : (seekerGroupGps ?? this.seekerGroupGps),
        hiderGroupGps:
            clearHiderGps ? null : (hiderGroupGps ?? this.hiderGroupGps),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'isHost': isHost,
        'roomCode': roomCode,
        'playerName': playerName,
        'relayBaseUrl': relayBaseUrl,
        'liveSyncEnabled': liveSyncEnabled,
        'autoAnswerEnabled': autoAnswerEnabled,
        'hideHiderPinFromSeeker': hideHiderPinFromSeeker,
        'seekerGroupGps': seekerGroupGps?.toJson(),
        'hiderGroupGps': hiderGroupGps?.toJson(),
      };

  factory GameLobbyState.fromJson(Map<String, dynamic> json) => GameLobbyState(
        enabled: json['enabled'] as bool? ?? false,
        isHost: json['isHost'] as bool? ?? false,
        roomCode: json['roomCode'] as String? ?? '',
        playerName: json['playerName'] as String? ?? 'Player',
        relayBaseUrl:
            json['relayBaseUrl'] as String? ?? defaultRelayBaseUrl,
        liveSyncEnabled: json['liveSyncEnabled'] as bool? ?? false,
        autoAnswerEnabled: json['autoAnswerEnabled'] as bool? ?? true,
        hideHiderPinFromSeeker:
            json['hideHiderPinFromSeeker'] as bool? ?? true,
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
      );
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

  /// Evaluates Measuring: true (Closer) if Hider's nearest landmark distance
  /// is strictly less than Seeker's nearest landmark distance.
  static ({
    bool isCloser,
    double seekerMinMeters,
    double hiderMinMeters,
  })? evaluateMeasuring({
    required GeoPoint seekerPosition,
    required GeoPoint hiderPosition,
    required List<GeoPoint> landmarks,
  }) {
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
}
