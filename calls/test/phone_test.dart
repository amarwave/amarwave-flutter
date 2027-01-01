// What Dart asks of our Java and iPhone code, and the screen parts.
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:amarwave_calls/src/phone.dart';
import 'package:amarwave_calls/src/types.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('amarwave_calls');
  final asked = <String>[];
  Object? Function(MethodCall) answer = (_) => null;

  void phoneIs(TargetPlatform kind) {
    debugDefaultTargetPlatformOverride = kind;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    asked.clear();
    answer = (_) => null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call.method);
      return answer(call);
    });
  }

  Future<void> say(String event, [Object? body]) => binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name, channel.codec.encodeMethodCall(MethodCall(event, body)), (_) {});

  void app(AppLifecycleState state) => binding.handleAppLifecycleStateChanged(state);

  const call = CallNews(id: 'c1', video: false, by: 'sara', people: {}, key: 'KEY');

  test('Android: rings in the app only when the user sees it', () async {
    phoneIs(TargetPlatform.android);
    final phone = Phone(), rang = <bool>[];
    app(AppLifecycleState.resumed);
    phone.whenShown(call, 'ali', rang.add);
    expect(rang, [false]);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
      app(s);
    }
    phone.whenShown(call, 'ali', rang.add);
    expect((rang, phone.isHidden), ([false], false));
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      app(s);
    }
    expect(rang, [false, true]);
    debugDefaultTargetPlatformOverride = null;
  });

  test('the service runs as long as the call, and hears about the background', () async {
    phoneIs(TargetPlatform.android);
    Map<Object?, Object?>? with_;
    answer = (c) {
      if (c.method == 'start') with_ = c.arguments as Map;
      return null;
    };
    app(AppLifecycleState.resumed);
    final seen = <bool>[];
    final stop = Phone().start('https://api.test', call, 'ali', const CallNotification(title: 'Anruf'), seen.add);
    await pumpEventQueue();
    expect(with_!['call'], '{"api":"https://api.test","id":"c1","user":"ali","key":"KEY"}');
    expect((with_!['texts'] as Map)['title'], 'Anruf');
    for (final s in [
      AppLifecycleState.inactive, AppLifecycleState.resumed, // a question of the phone
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      app(s);
    }
    expect(seen, [false, true, false]);
    stop();
    await pumpEventQueue();
    expect(asked, ['start', 'stop']);
    debugDefaultTargetPlatformOverride = null;
  });

  test('iPhone: CallKit rings, and the app only when it cannot', () async {
    phoneIs(TargetPlatform.iOS);
    final phone = Phone(), rang = <bool>[];
    for (final (rings, expected) in [(true, 0), (false, 1)]) {
      answer = (_) => rings;
      rang.clear();
      phone.whenShown(call, 'ali', rang.add);
      await pumpEventQueue();
      expect(rang.length, expected);
    }
    answer = (_) => throw PlatformException(code: 'x');
    phone.whenShown(call, 'ali', rang.add);
    await pumpEventQueue();
    expect(rang.length, 2);
    debugDefaultTargetPlatformOverride = null;
  });

  test('events of the phone, and the address for calls', () async {
    phoneIs(TargetPlatform.iOS);
    answer = (c) => switch (c.method) {
          'token' => 'aa11',
          'takeAnswered' => '{"id":"c1","video":true,"by":"sara","user":"ali","key":"K","version":3,"seconds":45}',
          _ => null,
        };
    final heard = <Object>[];
    final phone = Phone()
      ..setRinging('https://api.test', const CallRinging(),
          answered: () => heard.add('answered'), hangUp: () => heard.add('hangUp'), mute: heard.add, token: heard.add);
    await pumpEventQueue();
    await say('answered');
    await say('mute', true);
    await say('hangUp');
    await say('token', 'bb22');
    expect(heard, ['aa11', 'answered', true, 'hangUp', 'bb22']);
    final it = (await phone.takeAnswered())!;
    expect((it.user, it.call.by, it.call.video, it.call.version, it.call.people['ali']),
        ('ali', 'sara', true, 3, PersonState.ringing));
    debugDefaultTargetPlatformOverride = null;
  });

  test('a phone without our code: says so and goes on', () async {
    phoneIs(TargetPlatform.android);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    final phone = Phone()..setNames({'sara': 'Sara Khan'});
    expect(await phone.takeAnswered(), isNull);
    expect(await phone.canFillLockScreen(), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('CallView: two people, a group, who rings and who is silent', (t) async {
    final x = World();
    final call = await x.calls.start(['sara']);
    await t.pump();
    await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: CallView(call: call, name: (id) => id == 'sara' ? 'Sara Khan' : id)));
    expect(find.text('Sara Khan …'), findsOneWidget);
    expect(find.text('S'), findsOneWidget);
    final big = t.getSize(find.byKey(const ValueKey('tile sara')));
    expect(big, t.getSize(find.byType(CallView)));
    expect(t.getSize(find.byKey(const ValueKey('tile ali'))), const Size(96, 136));

    x.media.rooms.single.muted['sara'] = false;
    x.news(version: 2, people: {'ali': 'in', 'sara': 'in', 'nila': 'in', 'rafi': 'ringing', 'old': 'left'});
    await t.pump();
    expect(find.text('Sara Khan'), findsOneWidget);
    expect(find.text('nila 🔇'), findsOneWidget);
    expect(find.text('rafi …'), findsOneWidget);
    expect(find.textContaining('old'), findsNothing);
    final tile = t.getSize(find.byKey(const ValueKey('tile sara')));
    expect(tile.width, lessThan(big.width / 2));
    expect(tile.height, lessThan(big.height / 2));
    await call.hangUp();
    await t.pump();
  });
}
