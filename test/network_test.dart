// A bad network, against a small local server that fails in different ways.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amarwave/amarwave.dart';
import 'package:test/test.dart';

const _ms = Duration(milliseconds: 1);

Future<void> _until(String what, bool Function() check) async {
  final end = DateTime.now().add(const Duration(seconds: 8));
  while (!check()) {
    if (DateTime.now().isAfter(end)) fail('timeout: $what');
    await Future<void>.delayed(_ms * 5);
  }
}

class _Server {
  _Server._(this._http, this._dead, this._silent, this._auth)
      : port = _http.port;

  final HttpServer _http;
  final int port;

  /// Connections that are open but never answer.
  final bool Function(int n) _dead;

  /// Tries that get no answer at all.
  final bool Function(int n) _silent;
  final void Function(int n, HttpResponse res)? _auth;

  final List<WebSocket> open = [];
  final List<Map<String, dynamic>> subs = [];
  int tries = 0;
  int asked = 0;

  static Future<_Server> start({
    int port = 0,
    bool Function(int n)? dead,
    bool Function(int n)? silent,
    void Function(int n, HttpResponse res)? auth,
  }) async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final server =
        _Server._(http, dead ?? (_) => false, silent ?? (_) => false, auth);
    http.listen(server._answer);
    addTearDown(server.stop);
    return server;
  }

  Future<void> _answer(HttpRequest req) async {
    if (req.uri.path == '/auth') {
      await utf8.decoder.bind(req).join();
      _auth!(++asked, req.response);
      return;
    }
    final n = ++tries;
    if (_silent(n)) return;
    final ws = await WebSocketTransformer.upgrade(req);
    open.add(ws);
    void send(String event, Object data, [String? channel]) {
      if (ws.readyState != WebSocket.open) return;
      ws.add(jsonEncode(
          {'event': event, 'data': data, 'channel': channel, 'id': '$n-0'}));
    }

    send('amarwave:connection_established', {'socket_id': '$n.5'});
    ws.listen((raw) {
      if (_dead(n)) return;
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      final data = msg['data'] as Map<String, dynamic>;
      if (msg['event'] == 'amarwave:ping') send('amarwave:pong', {});
      if (msg['event'] == 'amarwave:subscribe') {
        subs.add(data);
        send('amarwave_internal:subscription_succeeded', {},
            data['channel'] as String);
      }
    }, onDone: () => open.remove(ws));
  }

  void drop() {
    for (final ws in [...open]) {
      ws.close();
    }
  }

  Future<void> stop() async {
    drop();
    await _http.close(force: true);
  }

  AmarWave client({
    int maxRetries = 0,
    Duration activityTimeout = const Duration(seconds: 25),
    Duration pongTimeout = const Duration(seconds: 15),
    Duration connectTimeout = const Duration(seconds: 20),
    Duration delay = const Duration(milliseconds: 5),
  }) {
    final url = 'http://127.0.0.1:$port/auth';
    final aw = AmarWave(AmarWaveConfig(
      appKey: 'k',
      wsHost: '127.0.0.1',
      wsPort: port,
      reconnectDelay: delay,
      maxReconnectDelay: delay * 4,
      maxRetries: maxRetries,
      activityTimeout: activityTimeout,
      pongTimeout: pongTimeout,
      connectTimeout: connectTimeout,
      authEndpoint: url,
      userAuthEndpoint: url,
    ));
    addTearDown(aw.disconnect);
    return aw;
  }
}

void main() {
  test('comes back after a long outage and asks for what it missed', () async {
    final first = await _Server.start();
    final aw = first.client();
    var tries = 0;
    aw.bind('connecting', (_) => tries++);
    final news = aw.subscribe('news');
    await _until('subscribed', () => news.isSubscribed);
    await first.stop();
    await _until('many tries', () => tries > 12);
    expect(news.isSubscribed, isFalse);
    final second = await _Server.start(port: first.port);
    await _until('subscribed again', () => news.isSubscribed);
    expect(second.subs, [
      {'channel': 'news', 'last_event_id': '1-0'}
    ]);
  });

  test('still gives up with maxRetries', () async {
    final server = await _Server.start();
    final aw = server.client(maxRetries: 2);
    var tries = 0;
    aw.bind('connecting', (_) => tries++);
    aw.connect();
    await _until('connected', () => aw.state == AmarWaveState.connected);
    await server.stop();
    await _until('failed', () => aw.state == AmarWaveState.failed);
    await Future<void>.delayed(_ms * 200);
    expect(tries, 3);
  });

  test('leaves a dead connection that never answers', () async {
    final server = await _Server.start(dead: (n) => n == 1);
    final aw = server.client(activityTimeout: _ms * 50, pongTimeout: _ms * 200);
    aw.connect();
    await _until('a second connection', () => server.tries == 2);
    await Future<void>.delayed(_ms * 600);
    expect(server.tries, 2, reason: 'the good connection stays');
    expect(aw.state, AmarWaveState.connected);
  });

  test('does not wait forever while connecting', () async {
    final server = await _Server.start(silent: (n) => n < 3);
    final aw = server.client(connectTimeout: _ms * 200);
    aw.connect();
    await _until('connected', () => aw.state == AmarWaveState.connected);
    await Future<void>.delayed(_ms * 400);
    expect(server.tries, 3);
    expect(aw.state, AmarWaveState.connected);
  });

  test('asks the auth endpoint again, but not after a refusal', () async {
    final server = await _Server.start(auth: (n, res) {
      if (n == 2) return; // no answer at all
      if (n == 1) res.statusCode = 503;
      if (n == 3) res.write('<html>'); // the login page of a public Wi-Fi
      if (n == 4) res.write(jsonEncode({'auth': 'k:sig'}));
      if (n > 4) res.statusCode = 403;
      res.close();
    });
    final aw = server.client(connectTimeout: _ms * 300);
    final errors = <Object?>[];
    final orders = aw.subscribe('private-orders');
    orders.bind('error', (e) => errors.add(e));
    await _until('subscribed', () => orders.isSubscribed);
    expect(server.asked, 4);
    expect(errors, ['Auth failed: HTTP 503']);
    expect(server.subs.single['auth'], 'k:sig');

    final failed = <Object?>[];
    aw.user.bind('error', (e) => failed.add(e));
    aw.signin();
    aw.signin();
    await _until('refused', () => failed.isNotEmpty);
    await Future<void>.delayed(_ms * 100);
    expect(failed, ['Auth failed: HTTP 403']);
    expect(server.asked, 5);
  });

  test('checkConnection comes back at once', () async {
    final server = await _Server.start(dead: (n) => n == 1);
    final aw = server.client(
        delay: const Duration(minutes: 1), pongTimeout: _ms * 200);
    aw.checkConnection(); // nobody connected yet
    expect(aw.state, AmarWaveState.initialized);
    aw.connect();
    await _until('connected', () => aw.state == AmarWaveState.connected);
    aw.checkConnection();
    await _until('the dead connection is noticed',
        () => aw.state == AmarWaveState.disconnected);
    aw.checkConnection();
    aw.checkConnection();
    await _until('back at once', () => aw.state == AmarWaveState.connected);
    aw.checkConnection(); // a working connection stays
    await Future<void>.delayed(_ms * 400);
    expect(server.tries, 2);
    expect(aw.state, AmarWaveState.connected);

    aw.disconnect();
    aw.checkConnection();
    await Future<void>.delayed(_ms * 50);
    expect(aw.state, AmarWaveState.disconnected);
    expect(server.tries, 2);
  });

  test('disconnect and connect directly after each other', () async {
    final server = await _Server.start();
    final aw = server.client();
    final news = aw.subscribe('news');
    await _until('subscribed', () => news.isSubscribed);
    aw.disconnect();
    aw.connect();
    await _until('subscribed again', () => news.isSubscribed);
    server.drop();
    await _until('one more', () => server.tries == 3 && news.isSubscribed);
    await Future<void>.delayed(_ms * 200);
    expect(server.tries, 3);
  });
}
