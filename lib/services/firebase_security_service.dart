import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Manages Firebase initialization, Anonymous Authentication, and App Check
/// tokens for Firebase Realtime Database REST & SSE requests.
///
/// When Firebase platform configuration (such as `google-services.json` on
/// Android) is absent or running inside unit tests, initialization fails open
/// cleanly so local features and mock-HTTP tests continue working.
class FirebaseSecurityService {
  FirebaseSecurityService({
    Future<String?> Function({bool forceRefresh})? authTokenOverride,
    Future<String?> Function({bool forceRefresh})? appCheckTokenOverride,
    String? Function()? uidOverride,
    bool skipSdkInitialization = false,
  }) : this._internal(
          authTokenOverride,
          appCheckTokenOverride,
          uidOverride,
          skipSdkInitialization,
        );

  FirebaseSecurityService._internal(
    this._authTokenOverride,
    this._appCheckTokenOverride,
    this._uidOverride,
    this._skipSdkInitialization,
  );

  /// Lightweight constructor for tests using custom token/UID providers
  /// without calling native Firebase platform channels.
  factory FirebaseSecurityService.fake({
    String? uid,
    Future<String?> Function({bool forceRefresh})? authTokenProvider,
    Future<String?> Function({bool forceRefresh})? appCheckTokenProvider,
  }) {
    return FirebaseSecurityService(
      uidOverride: () => uid,
      authTokenOverride: authTokenProvider,
      appCheckTokenOverride: appCheckTokenProvider,
      skipSdkInitialization: true,
    );
  }

  final Future<String?> Function({bool forceRefresh})? _authTokenOverride;
  final Future<String?> Function({bool forceRefresh})? _appCheckTokenOverride;
  final String? Function()? _uidOverride;
  final bool _skipSdkInitialization;

  bool _initialized = false;
  bool _sdkConfigured = false;
  bool _appCheckActivated = false;
  Future<void>? _initInFlight;

  bool get isSdkConfigured => _sdkConfigured;
  bool get isAppCheckActivated => _appCheckActivated;

  String? get currentUid {
    if (_uidOverride != null) return _uidOverride();
    if (!_sdkConfigured) return null;
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  bool get isAuthenticated => (currentUid ?? '').isNotEmpty;

  Future<void> initialize() async {
    if (_initialized) return;
    if (_initInFlight != null) {
      await _initInFlight;
      return;
    }
    _initInFlight = _doInitialize();
    try {
      await _initInFlight;
    } finally {
      _initInFlight = null;
    }
  }

  Future<void> _doInitialize() async {
    if (_skipSdkInitialization) {
      _initialized = true;
      return;
    }
    try {
      final bindingName = WidgetsBinding.instance.runtimeType.toString();
      if (bindingName.contains('Test')) {
        _sdkConfigured = false;
        _initialized = true;
        return;
      }
    } catch (_) {
      // No WidgetsBinding (e.g. plain Dart test without native platform channels).
      _sdkConfigured = false;
      _initialized = true;
      return;
    }
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      _sdkConfigured = true;
    } catch (e) {
      _sdkConfigured = false;
      _initialized = true;
      final summary = e.toString().split('\n').first;
      debugPrint('Firebase SDK initialization skipped: $summary');
      return;
    }

    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? const AndroidDebugProvider()
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? const AppleDebugProvider()
            : const AppleAppAttestWithDeviceCheckFallbackProvider(),
      );
      _appCheckActivated = true;
    } catch (e) {
      _appCheckActivated = false;
      debugPrint('Firebase App Check activation skipped: $e');
    }

    try {
      final auth = FirebaseAuth.instance;
      if (auth.currentUser == null) {
        await auth.signInAnonymously();
      }
    } catch (e) {
      debugPrint('Firebase Anonymous Auth sign-in failed: $e');
    }

    _initialized = true;
  }

  /// Returns the current Firebase Auth ID token for `?auth=<token>` query
  /// authorization, signing in anonymously first if needed.
  Future<String?> getAuthIdToken({bool forceRefresh = false}) async {
    if (_authTokenOverride != null) {
      return _authTokenOverride(forceRefresh: forceRefresh);
    }
    if (!_initialized) {
      await initialize();
    }
    if (!_sdkConfigured) return null;
    try {
      final auth = FirebaseAuth.instance;
      var user = auth.currentUser;
      if (user == null) {
        final cred = await auth.signInAnonymously();
        user = cred.user;
      }
      return await user?.getIdToken(forceRefresh);
    } catch (e) {
      debugPrint('Firebase ID token fetch failed: $e');
      return null;
    }
  }

  /// Returns the current Firebase App Check token for `X-Firebase-AppCheck`.
  Future<String?> getAppCheckToken({bool forceRefresh = false}) async {
    if (_appCheckTokenOverride != null) {
      return _appCheckTokenOverride(forceRefresh: forceRefresh);
    }
    if (!_initialized) {
      await initialize();
    }
    if (!_sdkConfigured || !_appCheckActivated) return null;
    try {
      return await FirebaseAppCheck.instance.getToken(forceRefresh);
    } catch (e) {
      debugPrint('Firebase App Check token fetch failed: $e');
      return null;
    }
  }
}
