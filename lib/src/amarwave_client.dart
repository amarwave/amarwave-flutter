import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'beams.dart';
import 'channel.dart';
import 'config.dart';
import 'connection.dart';
import 'crypto.dart' as aw_crypto;
import 'event_emitter.dart';
import 'user.dart';

/// Close code of the server after it disconnected the user.
const _userDisconnected = 4009;

/// AmarWave real-time WebSocket client.
///
/// Example:
/// ```dart
/// final aw = AmarWave(
///   AmarWaveConfig(appKey: 'KEY', appSecret: 'SECRET'),
/// );
///
/// final ch = aw.subscribe('public-chat');
/// ch.bind('message', (data) => print(data));
/// ch.publish('message', {'user': 'Ali', 'text': 'Hello!'});
/// ```
class AmarWave extends EventEmitter {
  /// Socket ID assigned by the server. `null` when disconnected.
  String? socketId;

  /// Current connection state.
  AmarWaveState state = AmarWaveState.initialized;

  /// Connection proxy. Exposes [AmarWaveConnection.state] and
  /// [AmarWaveConnection.socketId], and lets you bind lifecycle events.
  late final AmarWaveConnection connection;

  /// The signed-in user. See [signin].
  final AmarWaveUser user = AmarWaveUser();

  // ── Private ────────────────────────────────────────────────────────────────

  bool _signin = false;

  final AmarWaveConfig _cfg;

  WebSocketChannel? _ws;
  StreamSubscription? _wsSub;

  final Map<String, AmarWaveChannel> _channels = {};

  final List<Beams> _beams = [];
  String? _callToken;

  int _retries = 0;
  final _random = Random();

  /// [connect] was called, and nobody disconnected since.
  bool _wanted = false;
  String? _signingIn;

  Timer? _connTimer;
  Timer? _actTimer;
  Timer? _pongTimer;
  Timer? _reTimer;

  // ── Constructor ────────────────────────────────────────────────────────────

  AmarWave(AmarWaveConfig config) : _cfg = config {
    connection = AmarWaveConnection(() => socketId);
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Open the WebSocket. No-op if already connected/connecting.
  void connect() {
    if (state == AmarWaveState.connecting ||
        state == AmarWaveState.connected) {
      return;
    }
    _reset();
    _wanted = true;
    _retries = 0;
    _openSocket();
  }

  /// See now whether the connection still works, and connect again if not.
  ///
  /// Call it when the app is opened again and when the network changed, so that
  /// nobody has to wait for the next try.
  void checkConnection() {
    if (!_wanted) return;
    if (_ws == null) {
      _clearTimers();
      _retries = 0;
      _openSocket();
    } else if (state == AmarWaveState.connected && _pongTimer == null) {
      _ping();
    }
  }

  /// Close the connection. Auto-reconnect will not fire after this.
  void disconnect() {
    _wanted = false;
    _drop('user');
  }

  /// Subscribe to a channel. Auto-connects if needed.
  ///
  /// Returns the [AmarWaveChannel] immediately — safe to [AmarWaveChannel.bind]
  /// and [AmarWaveChannel.publish] before the subscription is confirmed.
  ///
  /// Example:
  /// ```dart
  /// final ch = aw.subscribe('public-chat');
  /// ch.bind('message', (data) => print(data));
  /// ```
  AmarWaveChannel subscribe(String channelName) {
    if (_channels.containsKey(channelName)) return _channels[channelName]!;

    final AmarWaveChannel ch;
    if (channelName.startsWith('presence-')) {
      ch = AmarWavePresenceChannel(channelName, _httpPublish, _sendClientEvent);
    } else {
      ch = AmarWaveChannel(channelName, _httpPublish, _sendClientEvent);
    }
    _channels[channelName] = ch;

    if (state == AmarWaveState.connected) {
      _doSubscribe(ch);
    } else {
      connect();
    }
    return ch;
  }

  /// Unsubscribe from a channel and remove it.
  void unsubscribe(String channelName) {
    if (!_channels.containsKey(channelName)) return;
    _channels.remove(channelName);
    _rawSend({'event': 'amarwave:unsubscribe', 'data': {'channel': channelName}});
  }

  /// Get an already-subscribed channel by name. Returns `null` if not found.
  AmarWaveChannel? channel(String channelName) => _channels[channelName];

  /// Top-level publish shortcut (no channel reference needed).
  ///
  /// POSTs to the HTTP API. Returns `true` on success, `false` on failure.
  ///
  /// Example:
  /// ```dart
  /// await aw.publish('public-chat', 'message', {'user': 'Ali', 'text': 'Hi'});
  /// ```
  Future<bool> publish(String channelName, String event, dynamic data) {
    return _httpPublish(channelName, event, data);
  }

  /// Say which user is on this connection. Your server at
  /// [AmarWaveConfig.userAuthEndpoint] confirms it. After a reconnect it is done
  /// again. Auto-connects if needed.
  ///
  /// ```dart
  /// aw.user.bind('new-order', (order) => print(order));
  /// aw.signin();
  /// ```
  void signin() {
    _signin = true;
    if (state != AmarWaveState.connected) {
      connect();
    } else if (user.id == null) {
      _doSignin();
    }
  }

  /// Push notifications for this app. Create it once and keep it.
  ///
  /// [storage] remembers the device. [authEndpoint] is the full address on your
  /// server that confirms the user, needed for [Beams.setUser]; [authHeaders]
  /// go with it, such as the login token of the user.
  Beams beams({
    required BeamsStorage storage,
    String? authEndpoint,
    Map<String, String> authHeaders = const {},
  }) {
    final beams =
        Beams(apiUrl, _cfg.appKey, storage, authEndpoint, authHeaders);
    _beams.add(beams);
    final token = _callToken;
    if (token != null) beams.setCallToken(token);
    return beams;
  }

  /// @internal `amarwave_calls` has the address of this iPhone for calls.
  void setCallToken(String token) {
    _callToken = token;
    for (final beams in _beams) {
      beams.setCallToken(token);
    }
  }

  // ── HTTP publish ───────────────────────────────────────────────────────────

  /// Protocol, host and port of the HTTP API, as `https://amarwave.com`.
  String get apiUrl {
    final apiPort = _cfg.resolvedApiPort;
    // Port 443 implies HTTPS regardless of forceTLS (cloud cluster resolves to 443)
    final useTLS = _cfg.resolvedApiTLS || apiPort == 443;
    final portStr = apiPort == (useTLS ? 443 : 80) ? '' : ':$apiPort';
    return '${useTLS ? 'https' : 'http'}://${_cfg.resolvedApiHost}$portStr';
  }

  /// @internal Called by Channel.publish() and aw.publish().
  Future<bool> _httpPublish(
      String channelName, String event, dynamic data) async {
    final c = _cfg;
    final url = Uri.parse('$apiUrl${c.apiPath}');

    try {
      final res = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'app_key': c.appKey,
          'app_secret': c.appSecret,
          'channel': channelName,
          'name': event,
          'data': data,
        }),
      );
      if (res.statusCode < 200 || res.statusCode >= 300) {
        // ignore: avoid_print
        print('[AmarWave] publish failed: HTTP ${res.statusCode} ${res.body.substring(0, min(res.body.length, 200))}');
        return false;
      }
      return true;
    } catch (e) {
      // ignore: avoid_print
      print('[AmarWave] publish error: $e');
      return false;
    }
  }

  // ── WebSocket lifecycle ────────────────────────────────────────────────────

  Uri _buildWsUri() {
    final c = _cfg;
    final useTLS = c.forceTLS;
    final scheme = useTLS ? 'wss' : 'ws';
    final port = useTLS ? c.resolvedWssPort : c.resolvedWsPort;
    final defaultPort = useTLS ? 443 : 80;
    final portStr = port == defaultPort ? '' : ':$port';
    return Uri.parse(
        '$scheme://${c.resolvedWsHost}$portStr${c.wsPath}?app_key=${Uri.encodeQueryComponent(c.appKey)}&members=1');
  }

  void _openSocket() {
    _setState(AmarWaveState.connecting);
    if (!_wanted) return; // a listener called disconnect()

    try {
      _ws = WebSocketChannel.connect(_buildWsUri());
    } catch (e) {
      _onError(e);
      return;
    }

    // The stream reports the same error.
    _ws!.ready.then((_) {}, onError: (_) {});
    _wsSub = _ws!.stream.listen(
      _onRawMessage,
      onError: (_) => _onError(_),
      onDone: () => _onClose(_ws?.closeCode),
    );
    _connTimer = Timer(_cfg.connectTimeout, () {
      _onError(TimeoutException('Connecting took too long'));
      _drop();
    });
  }

  /// Closes the socket without waiting for the answer, which a dead one never
  /// gives.
  void _drop([String? reason]) {
    final ws = _ws;
    _onClose();
    if (ws == null) return;
    final closed = reason == null ? ws.sink.close() : ws.sink.close(1000, reason);
    closed.then((_) {}, onError: (_) {});
  }

  void _onRawMessage(dynamic raw) {
    _clearPongTimer(); // any message shows that the connection works
    _resetActivity();
    if (raw is! String) return;

    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    // Parse nested JSON string (server may send data as a JSON-encoded string)
    if (msg['data'] is String) {
      try {
        msg['data'] = jsonDecode(msg['data'] as String);
      } catch (_) {
        // leave as string
      }
    }

    _handleMessage(msg);
  }

  /// The channel of a message, also the one with the events for the user.
  AmarWaveChannel? _channelOf(String? name) {
    final own = user.channel;
    return _channels[name] ?? (own != null && own.name == name ? own : null);
  }

  void _handleMessage(Map<String, dynamic> msg) {
    final event = msg['event'] as String? ?? '';
    final channelName = msg['channel'] as String?;
    final data = msg['data'];

    switch (event) {
      case 'amarwave:connection_established':
        final d = data as Map?;
        final sid = d?['socket_id'] as String?;
        if (sid != null) {
          socketId = sid;
          _retries = 0;
          _connTimer?.cancel();
          _setState(AmarWaveState.connected);
          // Re-subscribe all channels (also handles reconnect)
          for (final ch in _channels.values) {
            ch.isSubscribed = false;
            _doSubscribe(ch);
          }
          if (_signin) _doSignin();
        }

      case 'amarwave:signin_success':
        final signed = jsonDecode((data as Map)['user_data'] as String);
        _doSubscribe(user.signedIn(signed as Map<String, dynamic>,
            (name) => AmarWaveChannel(name, _httpPublish, _sendClientEvent)));

      case 'amarwave_internal:watchlist_events':
        user.watchlist.changed((data as Map)['events'] as List);

      case 'amarwave_internal:subscription_count':
        final ch = _channelOf(channelName);
        if (ch != null) {
          ch.subscriptionCount = (data as Map)['subscription_count'] as int;
          ch.fireEvent('subscription_count', ch.subscriptionCount);
        }

      case 'amarwave:cache_miss':
        _channelOf(channelName)?.fireEvent('cache_miss');

      case 'amarwave:disconnected':
        // The server closed the connections of this user: do not come back.
        if (data is Map && data['code'] == _userDisconnected) {
          _wanted = false;
        }
        emit(event, {'channel': channelName, 'data': data});

      case 'amarwave:error':
        final errMsg = data is Map
            ? (data['message'] as String? ?? 'Server error')
            : data?.toString() ?? 'Server error';
        if (errMsg.startsWith('user sign-in')) user.emit('error', errMsg);
        _onError(Exception(errMsg));

      case 'amarwave:pong':
        break;

      case 'amarwave_internal:subscription_succeeded':
        if (channelName != null) {
          final ch = _channelOf(channelName);
          if (ch != null) {
            ch.isSubscribed = true;
            ch.lastEventId ??= msg['id'] as String?;
            ch.fireEvent('subscribed', data);
            ch.fireEvent('amarwave_internal:subscription_succeeded', data);
            ch.flushQueue();
          }
        }

      case 'amarwave_internal:subscription_error':
        if (channelName != null) {
          _channels[channelName]?.fireEvent('error', data);
        }

      case 'amarwave_internal:member_added':
      case 'amarwave_internal:member_removed':
        _channels[channelName]?.fireEvent(event, data);

      default:
        final ch = _channelOf(channelName);
        if (ch != null) {
          ch.lastEventId = msg['id'] as String? ?? ch.lastEventId;
          ch.fireEvent(event, data);
        }
        // Bubble to instance listeners
        emit(event, {'channel': channelName, 'data': data});
    }
  }

  void _onError(dynamic err) {
    emit('error', err);
    connection.fireError(err);
    connection.fireState(state);
  }

  void _onClose([int? code]) {
    _reset();
    if (code == _userDisconnected) _wanted = false;

    final maxR = _cfg.maxRetries;
    final gaveUp = _wanted && maxR > 0 && _retries >= maxR;
    if (gaveUp) {
      // ignore: avoid_print
      print('[AmarWave] Max reconnect attempts reached.');
    } else if (_wanted) {
      _reTimer = Timer(_delay(_retries++), _openSocket);
    }
    // Last, because a listener may call connect().
    _setState(AmarWaveState.disconnected);
    if (gaveUp && state == AmarWaveState.disconnected) {
      _setState(AmarWaveState.failed);
    }
  }

  /// Forgets the socket and everything that belongs to it.
  void _reset() {
    _clearTimers();
    _wsSub?.cancel();
    _wsSub = null;
    _ws = null;
    socketId = null;
    user.left();
    for (final ch in _channels.values) {
      ch.isSubscribed = false;
      ch.subscriptionCount = null;
    }
  }

  /// Doubles with each try. Partly random, so that not everybody comes back at
  /// the same moment.
  Duration _delay(int tries) {
    final delay = min(
      _cfg.reconnectDelay.inMilliseconds * pow(2.0, min(tries, 20)),
      _cfg.maxReconnectDelay.inMilliseconds.toDouble(),
    );
    return Duration(milliseconds: (delay * (0.5 + _random.nextDouble() / 2)).round());
  }

  // ── Channel subscribe ──────────────────────────────────────────────────────

  void _doSubscribe(AmarWaveChannel ch) {
    final name = ch.name;
    final Map<String, dynamic> data = {'channel': name};

    if (name.startsWith('presence-')) {
      final secret = _cfg.appSecret;
      if (secret != null && secret.isNotEmpty) {
        final cd = jsonEncode({'user_id': aw_crypto.uid(), 'user_info': {}});
        final sig = aw_crypto.hmacSHA256(
            secret, '${socketId ?? ''}:$name:$cd');
        data['auth'] = '${_cfg.appKey}:$sig';
        data['channel_data'] = cd;
        _sendSubscribe(ch, data);
      } else {
        _serverAuth(ch, data);
      }
    } else if (name.startsWith('private-')) {
      final secret = _cfg.appSecret;
      if (secret != null && secret.isNotEmpty) {
        final sig = aw_crypto.hmacSHA256(
            secret, '${socketId ?? ''}:$name');
        data['auth'] = '${_cfg.appKey}:$sig';
        _sendSubscribe(ch, data);
      } else {
        _serverAuth(ch, data);
      }
    } else {
      _sendSubscribe(ch, data);
    }
  }

  void _sendSubscribe(AmarWaveChannel ch, Map<String, dynamic> data) {
    // After a reconnect the server first sends what this channel missed.
    if (ch.lastEventId != null) data['last_event_id'] = ch.lastEventId;
    if (ch is AmarWavePresenceChannel) ch.setMe(data['channel_data']);
    _rawSend({'event': 'amarwave:subscribe', 'data': data});
  }

  bool _sendClientEvent(String channel, String event, dynamic data) {
    if (state != AmarWaveState.connected) return false;
    _rawSend({'event': event, 'channel': channel, 'data': data});
    return true;
  }

  Future<void> _doSignin() async {
    final socket = socketId;
    if (_signingIn == socket) return;
    _signingIn = socket;
    final signed = await _askServer(_cfg.userAuthEndpoint, {}, () => _signin,
        (message) => user.emit('error', message));
    if (_signingIn == socket) _signingIn = null;
    if (signed == null) return;
    _rawSend({
      'event': 'amarwave:signin',
      'data': {'auth': signed['auth'], 'user_data': signed['user_data']},
    });
  }

  Future<void> _serverAuth(
      AmarWaveChannel ch, Map<String, dynamic> data) async {
    final signed = await _askServer(
        _cfg.authEndpoint,
        {'channel_name': ch.name},
        () => _channels[ch.name] == ch,
        (message) => ch.fireEvent('error', message));
    if (signed == null) return;
    data.addAll(signed);
    _sendSubscribe(ch, data);
  }

  /// Asks the app's own server for a signature. On a bad network it asks again,
  /// as long as the connection is the same and [wanted]. A refusal is final.
  /// [failed] hears about the first problem and about a refusal.
  Future<Map<String, dynamic>?> _askServer(
      String url,
      Map<String, dynamic> body,
      bool Function() wanted,
      void Function(String message) failed) async {
    final socket = socketId;
    bool same() => socket != null && socket == socketId && wanted();
    for (var tries = 0; same(); tries++) {
      String message;
      var refused = false;
      try {
        final res = await http
            .post(
              Uri.parse(url),
              headers: {'Content-Type': 'application/json', ..._cfg.authHeaders},
              body: jsonEncode({'socket_id': socket, ...body}),
            )
            .timeout(_cfg.connectTimeout);
        final status = res.statusCode;
        if (status >= 200 && status < 300) {
          final signed = jsonDecode(res.body) as Map<String, dynamic>;
          return same() ? signed : null; // connected again meanwhile
        }
        refused = status < 500 && status != 408 && status != 429;
        message = 'Auth failed: HTTP $status';
      } catch (e) {
        message = 'Auth request failed: $e';
      }
      if (!same()) return null;
      if (tries == 0 || refused) failed(message);
      if (refused) return null;
      // ignore: avoid_print
      print('[AmarWave] $message, trying again');
      await Future<void>.delayed(_delay(tries));
    }
    return null;
  }

  // ── Utilities ──────────────────────────────────────────────────────────────

  void _rawSend(Map<String, dynamic> payload) {
    try {
      _ws?.sink.add(jsonEncode(payload));
    } catch (e) {
      // ignore: avoid_print
      print('[AmarWave] send error: $e');
    }
  }

  void _setState(AmarWaveState s) {
    state = s;
    emit(s.name);
    connection.fireState(s);
  }

  void _resetActivity() {
    _clearActivityTimer();
    _actTimer = Timer(_cfg.activityTimeout, _ping);
  }

  void _ping() {
    _clearPongTimer();
    _rawSend({
      'event': 'amarwave:ping',
      'data': _cfg.disableStats ? {'stats': false} : <String, dynamic>{},
    });
    _pongTimer = Timer(_cfg.pongTimeout, () {
      // ignore: avoid_print
      print('[AmarWave] Pong timeout — reconnecting');
      _drop();
    });
  }

  void _clearActivityTimer() {
    _actTimer?.cancel();
    _actTimer = null;
  }

  void _clearPongTimer() {
    _pongTimer?.cancel();
    _pongTimer = null;
  }

  void _clearTimers() {
    _connTimer?.cancel();
    _connTimer = null;
    _clearActivityTimer();
    _clearPongTimer();
    _reTimer?.cancel();
    _reTimer = null;
  }
}
