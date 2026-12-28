import 'package:amarwave/amarwave.dart';
import 'package:amarwave/src/crypto.dart';
import 'package:test/test.dart';

void main() {
  test('signs a private channel', () {
    expect(
      hmacSHA256('test-secret', '123.456:private-chat'),
      '3bc65d5cd0a0506fdf791b8ac17654fcca6e5d98675585bcd4744a165f51146b',
    );
  });

  test('default cluster points to amarwave.com', () {
    const config = AmarWaveConfig(appKey: 'test-key', cluster: 'default');
    expect(config.resolvedWsHost, 'amarwave.com');
    expect(config.resolvedWssPort, 443);
    expect(config.resolvedApiHost, 'amarwave.com');
    expect(config.resolvedApiPort, 443);
  });

  test('listeners receive events until they are removed', () {
    final emitter = EventEmitter();
    final got = <dynamic>[];
    emitter.bind('message', got.add);
    emitter.bindGlobal((event, data) => got.add('$event:$data'));

    emitter.emit('message', 'hi');
    expect(got, ['hi', 'message:hi']);

    emitter.unbind('message');
    emitter.unbindGlobal();
    emitter.emit('message', 'again');
    expect(got, hasLength(2));
  });

  test('a presence channel keeps the member list', () {
    final ch = AmarWavePresenceChannel(
        'presence-room', (_, __, ___) async => true, (_, __, ___) => true);
    final log = <String>[];
    ch.bind('member_added', (m) => log.add('+${m['user_id']} ${ch.memberCount}'));
    ch.bind('member_removed', (m) => log.add('-${m['user_id']} ${ch.memberCount}'));

    ch.setMe('{"user_id":7,"user_info":{"name":"Me"}}');
    ch.fireEvent('subscribed', {
      'presence': {
        'count': 1,
        'ids': ['7'],
        'hash': {'7': null},
      },
    });
    expect(ch.me!['user_id'], '7');
    expect(ch.members.containsKey('7'), isTrue);

    ch.fireEvent('amarwave_internal:member_added', {
      'user_id': 'ali',
      'user_info': {'name': 'Ali'},
    });
    ch.fireEvent('amarwave_internal:member_removed', {'user_id': 'ali'});
    expect(log, ['+ali 2', '-ali 1']);
  });

  test('client events need a private or presence subscription', () {
    final sent = <String>[];
    AmarWaveChannel make(String name) =>
        AmarWaveChannel(name, (_, __, ___) async => true, (channel, event, data) {
          sent.add('$channel $event $data');
          return true;
        });
    final ch = make('private-room');
    expect(ch.sendClientEvent('typing'), isFalse);
    ch.isSubscribed = true;
    expect(ch.sendClientEvent('typing', {'on': true}), isTrue);
    expect(ch.sendClientEvent('client-stop'), isTrue);
    expect(sent, [
      'private-room client-typing {on: true}',
      'private-room client-stop {}',
    ]);
    expect(() => make('chat').sendClientEvent('typing'), throwsStateError);
  });
}
