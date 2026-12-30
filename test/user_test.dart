// Sign-in, events for one user and cache channels, against a small local server.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amarwave/amarwave.dart';
import 'package:test/test.dart';

typedef _Send = void Function(String event, Object data,
    [Map<String, Object> more]);

class _Server {
  _Server(this._http);

  final HttpServer _http;
  final List<WebSocket> sockets = [];

  int get port => _http.port;

  static Future<_Server> start(
      void Function(Map<String, dynamic> msg, _Send send, WebSocket ws)
          onMessage) async {
    final server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    server._http.listen((req) async {
      if (!WebSocketTransformer.isUpgradeRequest(req)) {
        await utf8.decoder.bind(req).join();
        if (req.uri.path == '/refuse') req.response.statusCode = 403;
        req.response.write(
            jsonEncode({'auth': 'test-key:sig', 'user_data': '{"id":"7"}'}));
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      server.sockets.add(ws);
      void send(String event, Object data, [Map<String, Object> more = const {}]) =>
          ws.add(jsonEncode({'event': event, 'data': jsonEncode(data), ...more}));
      send('amarwave:connection_established',
          {'socket_id': '${server.sockets.length}.5'});
      ws.listen((m) => onMessage(
          jsonDecode(m as String) as Map<String, dynamic>, send, ws));
    });
    return server;
  }

  AmarWave client([String path = 'user-auth']) => AmarWave(AmarWaveConfig(
        appKey: 'test-key',
        wsHost: '127.0.0.1',
        wsPort: port,
        reconnectDelay: const Duration(milliseconds: 10),
        userAuthEndpoint: 'http://127.0.0.1:$port/$path',
      ));

  Future<void> stop() async {
    for (final ws in sockets) {
      await ws.close();
    }
    await _http.close(force: true);
  }
}

void main() {
  test('signs in, gets its events, and stays away when disconnected', () async {
    final subscribed = <dynamic>[];
    final server = await _Server.start((msg, send, ws) {
      final data = msg['data'] as Map<String, dynamic>;
      if (msg['event'] == 'amarwave:signin') {
        send('amarwave:signin_success', {'user_data': data['user_data'] as String});
      }
      if (msg['event'] != 'amarwave:subscribe') return;
      subscribed.add(data);
      final channel = data['channel'] as String;
      send('amarwave_internal:subscription_succeeded', {},
          {'channel': channel, 'id': '5-0'});
      if (data['last_event_id'] == null) {
        send('order', {'n': 1}, {'channel': channel, 'id': '6-0'});
      } else {
        send('amarwave:disconnected',
            {'reason': 'user_disconnected', 'code': 4009});
        ws.close(4009);
      }
    });
    addTearDown(server.stop);

    final aw = server.client();
    addTearDown(aw.disconnect);
    final got = <String>[];
    aw.user.bindGlobal((event, data) => got.add('$event $data'));
    final order = aw.user.once('order');
    aw.signin();
    expect(await order, {'n': 1});
    expect(aw.user.id, '7');
    expect(got.first, 'signed_in {id: 7}');
    expect(aw.channel('#server-to-user-7'), isNull);

    await server.sockets.first.close();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(subscribed, [
      {'channel': '#server-to-user-7'},
      {'channel': '#server-to-user-7', 'last_event_id': '6-0'},
    ]);
    expect(server.sockets, hasLength(2));
    expect(aw.state, AmarWaveState.disconnected);
    expect(aw.user.id, isNull);
  });

  test('live subscriber count and who is online', () async {
    final server = await _Server.start((msg, send, ws) {
      final data = msg['data'] as Map<String, dynamic>;
      if (msg['event'] == 'amarwave:signin') {
        send('amarwave:signin_success', {'user_data': data['user_data'] as String});
        send('amarwave_internal:watchlist_events', {
          'events': [
            {'name': 'online', 'user_ids': ['1', '2']},
            {'name': 'offline', 'user_ids': ['1', '3']},
          ]
        });
      }
      final channel = data['channel'];
      if (channel != 'news') return; // the user's channel needs no answer here
      send('amarwave_internal:subscription_succeeded', {}, {'channel': channel});
      send('amarwave_internal:subscription_count', {'subscription_count': 125},
          {'channel': channel});
    });
    addTearDown(server.stop);
    final aw = server.client();
    addTearDown(aw.disconnect);

    final news = aw.subscribe('news');
    expect(news.subscriptionCount, isNull);
    expect(await news.once('subscription_count'), 125);
    expect(news.subscriptionCount, 125);

    final seen = <String>[];
    aw.user.watchlist.bindGlobal((event, ids) => seen.add('$event $ids'));
    final offline = aw.user.watchlist.once('offline');
    aw.signin();
    await offline;
    expect(seen, ['online [1, 2]', 'offline [1, 3]']);
    expect(aw.user.watchlist.online, {'2'});
    aw.disconnect();
    expect(aw.user.watchlist.online, isEmpty);
  });

  test('tells when the sign-in fails', () async {
    final server = await _Server.start((msg, send, ws) {
      if (msg['event'] == 'amarwave:signin') {
        send('amarwave:error', {'message': 'user sign-in failed', 'code': 4009});
      }
    });
    addTearDown(server.stop);
    const wanted = {
      'refuse': 'Auth failed: HTTP 403',
      'user-auth': 'user sign-in failed',
    };
    for (final entry in wanted.entries) {
      final aw = server.client(entry.key);
      final failed = aw.user.once('error');
      aw.signin();
      expect(await failed, entry.value);
      aw.disconnect();
    }
  });

  test('cache channel', () async {
    final server = await _Server.start((msg, send, ws) {
      if (msg['event'] != 'amarwave:subscribe') return;
      final channel = (msg['data'] as Map)['channel'] as String;
      send('amarwave_internal:subscription_succeeded', {}, {'channel': channel});
      if (channel == 'cache-empty') {
        send('amarwave:cache_miss', {}, {'channel': channel});
      } else {
        send('price', {'v': 2}, {'channel': channel, 'id': '3-0'});
      }
    });
    addTearDown(server.stop);
    final aw = server.client();
    addTearDown(aw.disconnect);
    await aw.subscribe('cache-empty').once('cache_miss');
    expect(await aw.subscribe('cache-btc').once('price'), {'v': 2});
  });
}
