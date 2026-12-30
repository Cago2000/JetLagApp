import 'api_cache.dart';

/// Web / unsupported platforms: no persistent storage (memory cache only).
ApiCacheStore? createApiCacheStore({String subdirectory = 'api_cache'}) => null;
