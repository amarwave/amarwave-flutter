// ignore_for_file: constant_identifier_names

// ─── Cluster map ─────────────────────────────────────────────────────────────

class _ClusterEntry {
  final String wsHost;
  final int wsPort;
  final int wssPort;
  final String apiHost;
  final int apiPort;
  const _ClusterEntry(
      this.wsHost, this.wsPort, this.wssPort, this.apiHost, this.apiPort);
}

/// Maps cluster shorthand names to their resolved WebSocket and API endpoints.
///
/// Both `"default"` and named clusters resolve to `amarwave.com`.
const Map<String, _ClusterEntry> _clusters = {
  'default': _ClusterEntry('amarwave.com', 80, 443, 'amarwave.com', 443),
  'local':   _ClusterEntry('localhost',   3001, 3001, 'localhost',  8000),
  'eu':      _ClusterEntry('amarwave.com', 80, 443, 'amarwave.com', 443),
  'us':      _ClusterEntry('amarwave.com', 80, 443, 'amarwave.com', 443),
  'ap1':     _ClusterEntry('amarwave.com', 80, 443, 'amarwave.com', 443),
  'ap2':     _ClusterEntry('amarwave.com', 80, 443, 'amarwave.com', 443),
};

// ─── Local server ─────────────────────────────────────────────────────────────

/// 10.x.x.x, 127.x.x.x, 172.16.x.x to 172.31.x.x and 192.168.x.x
final _localIPv4 = RegExp(
    r'^((10|127)(\.\d{1,3}){3}|172\.(1[6-9]|2\d|3[01])(\.\d{1,3}){2}|192\.168(\.\d{1,3}){2})$');

/// True for a server on the developer's own PC or local network. TLS is off by
/// default only for these. Looks at the text of the host and makes no DNS lookup.
bool _isLocalServer(String? cluster, String host) {
  final h = host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  return cluster?.toLowerCase() == 'local' ||
      h == 'localhost' ||
      h.endsWith('.localhost') ||
      h == '::1' ||
      _localIPv4.hasMatch(h);
}

// ─── AmarWaveConfig ───────────────────────────────────────────────────────────

/// Configuration for the AmarWave WebSocket client.
///
/// Only [appKey] is required. Use [cluster] to connect to a named AmarWave
/// cluster — all host/port values are resolved automatically.
///
/// Example:
/// ```dart
/// final aw = AmarWave(
///   AmarWaveConfig(
///     appKey: 'my-app-key',
///     cluster: 'default',   // resolves amarwave.com automatically
///   ),
/// );
/// ```
class AmarWaveConfig {
  /// Your AmarWave application key (required).
  final String appKey;

  /// Your AmarWave application secret.
  /// Used for client-side HMAC signing of private/presence channels.
  /// ⚠️  Do not expose in production — use [authEndpoint] instead.
  final String? appSecret;

  /// Named cluster shorthand. Automatically resolves [wsHost], [wsPort],
  /// [wssPort], [apiHost], and [apiPort].
  ///
  /// Built-in clusters: `'default'`, `'eu'`, `'us'`, `'ap1'`, `'ap2'`.
  /// Default: `'default'`. Not used when you set [wsHost].
  final String? cluster;

  /// WebSocket server hostname override.
  /// Leave it out to connect to amarwave.com.
  String get wsHost => resolvedWsHost;
  final String? _wsHost;

  /// WebSocket plain port (ws://) override.
  /// Leave at default `3001` (or omit) when using [cluster].
  final int wsPort;

  /// WebSocket TLS port (wss://). Used when [forceTLS] is true. Default: `443`.
  final int wssPort;

  /// HTTP API hostname for publishing events.
  /// Defaults to the cluster's API host, then falls back to [wsHost].
  final String? apiHost;

  /// HTTP API port. Default: `8000` (overridden by cluster when using [cluster]).
  final int apiPort;

  /// HTTP API trigger path. Default: `'/api/v1/trigger'`.
  final String apiPath;

  /// WebSocket upgrade path. Default: `'/ws'`.
  final String wsPath;

  final bool? _forceTLS;

  /// Whether to use `wss://` and `https://`.
  ///
  /// Default: `true`. It is `false` by default only for a local server
  /// (`localhost` or a private network IP address).
  bool get forceTLS => _forceTLS ?? !_isLocalServer(cluster, resolvedWsHost);

  /// Whether the HTTP API uses `https://`. Follows [forceTLS] when it is set.
  bool get resolvedApiTLS =>
      _forceTLS ?? !_isLocalServer(cluster, resolvedApiHost);

  /// Server-side channel authentication endpoint URL.
  /// Required for private- and presence- channels when [appSecret] is not set.
  final String authEndpoint;

  /// Full address on your server that confirms the user for `aw.signin()`.
  final String userAuthEndpoint;

  /// Extra HTTP headers sent with every authentication request.
  final Map<String, String> authHeaders;

  /// Base delay before the first reconnect attempt (exponential backoff).
  final Duration reconnectDelay;

  /// Maximum delay between reconnect attempts.
  final Duration maxReconnectDelay;

  /// Maximum number of reconnect attempts before giving up. 0 never gives up.
  final int maxRetries;

  /// Inactivity timeout. If no message is received within this window,
  /// a ping is sent to keep the connection alive.
  final Duration activityTimeout;

  /// How long to wait for a pong before closing and reconnecting.
  final Duration pongTimeout;

  /// How long connecting may take before it is tried again. Also for one
  /// request to your auth endpoints.
  final Duration connectTimeout;

  /// Disable usage stat reporting in ping payloads.
  final bool disableStats;

  const AmarWaveConfig({
    required this.appKey,
    this.appSecret,
    this.cluster,
    String? wsHost,
    this.wsPort = 3001,
    this.wssPort = 443,
    this.apiHost,
    this.apiPort = 8000,
    this.apiPath = '/api/v1/trigger',
    this.wsPath = '/ws',
    bool? forceTLS,
    this.authEndpoint = '/broadcasting/auth',
    this.userAuthEndpoint = '/broadcasting/user-auth',
    this.authHeaders = const {},
    this.reconnectDelay = const Duration(seconds: 1),
    this.maxReconnectDelay = const Duration(seconds: 30),
    this.maxRetries = 0,
    this.activityTimeout = const Duration(seconds: 25),
    this.pongTimeout = const Duration(seconds: 15),
    this.connectTimeout = const Duration(seconds: 20),
    this.disableStats = false,
  })  : _wsHost = wsHost,
        _forceTLS = forceTLS;

  // ── Resolved accessors ────────────────────────────────────────────────────

  /// The entry for [cluster], or null when [wsHost] is set.
  _ClusterEntry? get _entry => _wsHost != null
      ? null
      : _clusters[cluster?.toLowerCase()] ?? _clusters['default'];

  /// Resolved WebSocket hostname.
  /// Cluster value is used when [wsHost] was not set.
  String get resolvedWsHost => _wsHost ?? _entry!.wsHost;

  /// Resolved plain WebSocket port.
  /// Cluster value is used when [wsPort] was not explicitly changed from its
  /// default of `3001`.
  int get resolvedWsPort {
    final e = _entry;
    if (e != null && wsPort == 3001) return e.wsPort;
    return wsPort;
  }

  /// Resolved TLS WebSocket port.
  /// Cluster value is used when [wssPort] was not explicitly changed from its
  /// default of `443`.
  int get resolvedWssPort {
    final e = _entry;
    if (e != null && wssPort == 443) return e.wssPort;
    return wssPort;
  }

  /// Resolved HTTP API hostname.
  String get resolvedApiHost {
    if (apiHost != null) return apiHost!;
    final e = _entry;
    if (e != null) return e.apiHost;
    return resolvedWsHost;
  }

  /// Resolved HTTP API port.
  /// Cluster value is used when [apiPort] was not explicitly changed from its
  /// default of `8000`.
  int get resolvedApiPort {
    if (apiHost != null) return apiPort; // explicit apiHost → trust apiPort
    final e = _entry;
    if (e != null && apiPort == 8000) return e.apiPort;
    return apiPort;
  }
}
