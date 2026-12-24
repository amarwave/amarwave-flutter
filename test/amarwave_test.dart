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
}
