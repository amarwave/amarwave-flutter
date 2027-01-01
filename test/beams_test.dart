import 'dart:convert';
import 'dart:io';

import 'package:amarwave/amarwave.dart';
import 'package:test/test.dart';

class MemoryStorage implements BeamsStorage {
  final saved = <String, String>{};

  @override
  Future<String?> read(String key) async => saved[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      saved.remove(key);
    } else {
      saved[key] = value;
    }
  }
}

/// A small copy of the server on this computer.
class FakeServer {
  final HttpServer http;
  final devices = <String, Map<String, dynamic>>{};
  int next = 1;
  int calls = 0;
  final reports = <String>[];

  FakeServer(this.http) {
    http.listen((request) async {
      calls++;
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
      final (status, json) = answer(request.uri.path, body, request.headers.value('authorization'));
      request.response.statusCode = status;
      request.response.write(jsonEncode(json));
      await request.response.close();
    });
  }

  Map<String, dynamic> view(Map<String, dynamic> d) =>
      {'device_id': d['device_id'], 'user_id': d['user_id'], 'interests': d['interests']};

  (int, Map<String, dynamic>) answer(String path, Map<String, dynamic> req, String? login) {
    if (path == '/shop/auth') {
      return login == 'Bearer ali'
          ? (200, {'auth': 'KEY:${req['device_id']}|${req['user_id']}'})
          : (404, {});
    }
    expect(req['app_key'], 'KEY');
    if (path == '/api/v1/beams/browser/reports') {
      reports.add('${req['report']} ${req['event']}');
      return req['report'] == 'wrong' ? (400, {'message': 'the report code is not valid'}) : (200, {});
    }
    final parts = path.replaceFirst('/api/v1/beams/browser/devices', '').split('/');
    if (parts.length == 1) {
      var device = devices[req['device_id']];
      final known = device != null && device['token'] == req['token'];
      if (!known) {
        final id = '${next++}';
        device = {'device_id': id, 'token': 'secret', 'user_id': '', 'interests': <String>[]};
        devices[id] = device;
      }
      device['fcm'] = '${req['platform']}:${req['fcm_token']}';
      device['voip'] = req['voip_token'];
      return (200, {'data': {...view(device), if (!known) 'token': 'secret'}});
    }
    final device = devices[parts[1]];
    if (device == null || device['token'] != req['token']) {
      return (404, {'message': 'device not found'});
    }
    if (parts[2] == 'delete') devices.remove(parts[1]);
    if (parts[2] == 'user') device['user_id'] = req['user_id'];
    if (parts[2] == 'interests') {
      final remove = req['remove'] as List? ?? const [];
      final add = req['add'] as List? ?? const [];
      device['interests'] = [
        for (final name in device['interests'] as List)
          if (!remove.contains(name)) name,
        ...add,
      ];
    }
    return (200, {'data': view(device)});
  }
}

void main() {
  test('Beams saves the phone, its interests and its user', () async {
    final server = FakeServer(await HttpServer.bind('127.0.0.1', 0));
    addTearDown(() => server.http.close(force: true));
    final port = server.http.port;
    final aw = AmarWave(AmarWaveConfig(appKey: 'KEY', apiHost: '127.0.0.1', apiPort: port));
    final storage = MemoryStorage();
    final auth = 'http://127.0.0.1:$port/shop/auth';
    Beams create([Map<String, String> headers = const {'Authorization': 'Bearer ali'}]) =>
        aw.beams(storage: storage, authEndpoint: auth, authHeaders: headers);
    Future<List<Object?>> state(Beams b) async {
      final s = await b.state;
      return [s?.deviceId, s?.userId, ...?s?.interests];
    }

    Matcher problem(String text) =>
        throwsA(isA<BeamsException>().having((e) => e.message, 'message', contains(text)));

    final beams = create();
    expect(await beams.state, isNull);
    await expectLater(beams.addInterest('news'), problem('Call start() first'));
    await beams.start('t1', 'android');
    await Future.wait([
      beams.addInterest('news'),
      beams.addInterest('sport'),
      beams.addInterest('news'),
      beams.setUser('ali'),
    ]);
    await beams.removeInterest('sport');
    expect(await state(beams), ['1', 'ali', 'news']);

    // After a restart nothing is asked, and a new Firebase token keeps the device
    final calls = server.calls;
    final again = create();
    await again.start('t1', 'android');
    await again.addInterest('news');
    expect(server.calls, calls);
    await again.start('t2', 'android');
    expect(server.devices['1']!['fcm'], 'android:t2');
    expect(await state(again), ['1', 'ali', 'news']);
    await again.clearUser();
    expect(await state(again), ['1', null, 'news']);

    // The server deleted the device
    server.devices.clear();
    await again.addInterest('sport');
    expect(await state(again), ['2', null, 'news', 'sport']);

    // The customer's server says no. Its 404 must not look like a missing device
    await expectLater(create(const {}).setUser('sara'), problem('did not confirm'));
    await expectLater(aw.beams(storage: storage).setUser('sara'), problem('authEndpoint'));
    expect(server.next, 3);

    await again.stop();
    expect(await again.state, isNull);
    expect(server.devices, isEmpty);

    await again.opened({'amarwave_report': 'c1', 'url': '/inbox'});
    await again.delivered({'amarwave_report': 'c1'});
    await again.opened({'amarwave_report': 'wrong'});
    await again.opened({'url': '/from-somebody-else'});
    expect(server.reports, ['c1 opened', 'c1 delivered', 'wrong opened']);
  });

  test('an iPhone that only rings for calls needs no Firebase', () async {
    final server = FakeServer(await HttpServer.bind('127.0.0.1', 0));
    addTearDown(() => server.http.close(force: true));
    AmarWave make() => AmarWave(
        AmarWaveConfig(appKey: 'KEY', apiHost: '127.0.0.1', apiPort: server.http.port));
    final aw = make();
    expect(aw.apiUrl, 'http://127.0.0.1:${server.http.port}');
    final storage = MemoryStorage();
    final beams = aw.beams(storage: storage);
    await expectLater(beams.start(null, 'android'), throwsA(isA<BeamsException>()));
    final started = beams.start(null, 'ios');
    await pumpEventQueue();
    expect(server.calls, 0, reason: 'waits for Apple');
    aw.setCallToken('aa11');
    expect((await started).deviceId, '1');
    expect((server.devices['1']!['fcm'], server.devices['1']!['voip']), ('ios:null', 'aa11'));

    // After a restart nothing is asked. A new address is sent, also without start()
    final later = make()..setCallToken('aa11');
    final again = later.beams(storage: storage);
    await again.start(null, 'ios');
    expect(server.calls, 1);
    later.setCallToken('bb22');
    await again.addInterest('news');
    expect(server.devices['1']!['voip'], 'bb22');
    await again.start('fcm', 'ios');
    expect((server.devices['1']!['fcm'], server.devices['1']!['voip']), ('ios:fcm', 'bb22'));
    expect(server.devices.length, 1);
  });
}
