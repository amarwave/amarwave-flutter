// The app of the test in the emulator and the simulator. It tells server.mjs what happens.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:amarwave/amarwave.dart';
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:livekit_client/livekit_client.dart' as lk;

const host = 'localhost'; // adb reverse brings it to the computer
const url = 'http://$host:4500';
Future<Map<String, dynamic>> ask(String path, [Map<String, Object?> body = const {}]) async =>
    jsonDecode((await http.post(Uri.parse('$url$path'), body: jsonEncode(body))).body) as Map<String, dynamic>;
Future<void> note(String text) async {
  await ask('/note', {'note': text});
}

Future<void> wait(num seconds) => Future.delayed(Duration(milliseconds: (seconds * 1000).round()));

final aw = AmarWave(AmarWaveConfig(appKey: 'YOUR_APP_KEY', apiHost: host, apiPort: 4500, forceTLS: false));
final calls = AmarWaveCalls(aw, authEndpoint: '$url/auth', ringing: const CallRinging(answer: 'Answer', decline: 'Decline'));
final shown = ValueNotifier<AmarWaveCall?>(null);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  aw.user.id = 'ali';
  calls.setNames({'sara': 'Sara Khan'});
  calls.onIncoming = (call) {
    note('incoming ${call.id}: ${call.state.name}');
    show(call);
  };
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: ValueListenableBuilder(
      valueListenable: shown,
      builder: (context, call, _) => call == null
          ? const Center(child: Text('No call'))
          : CallView(call: call, name: (id) => id == 'sara' ? 'Sara Khan' : 'Ali'),
    ),
  ));
  unawaited(run().catchError((Object e, StackTrace s) => note('FAILED $e $s')));
}

void show(AmarWaveCall call) {
  shown.value = call;
  var last = call.state;
  call.addListener(() {
    if (call.state != last) note('state ${(last = call.state).name}');
  });
  call.ended.then((why) {
    note('ended: $why');
    if (shown.value == call) shown.value = null;
  });
}

Future<bool> until(bool Function() ok, [int seconds = 40]) async {
  for (var i = 0; i < seconds * 10 && !ok(); i++) {
    await wait(0.1);
  }
  return ok();
}

/// Does the picture of sara arrive, and not only the news of it?
Future<void> pictures(AmarWaveCall call) async {
  await until(() => call.picture('sara') != null, 20);
  final track = call.picture('sara');
  if (track is! lk.RemoteVideoTrack) return note('no picture of sara');
  num frames = 0;
  await until(() {
    track.getReceiverStats().then((s) => frames = s?.framesDecoded ?? 0);
    return frames > 20;
  }, 20);
  await note('pictures of sara: ${frames > 20 ? 'many' : frames}');
}

Future<void> run() async {
  final mode = (await ask('/mode'))['mode'];
  await note('started, mode $mode, allowed ${await calls.askPermissions(video: Platform.isAndroid)}');
  if (mode == 'wait' || mode == 'ask') return;

  final camera = Platform.isAndroid; // the simulator of the iPhone has none
  await note('1. I call');
  final call = await calls.start(['sara'], video: camera);
  show(call);
  await until(() => call.state != CallState.connecting);
  await note('connected: ${call.state.name}, camera ${call.cameraIsOn}, loudspeaker ${call.speaker}');
  await pictures(call);
  await call.mute();
  await note('muted ${call.muted}');
  await call.unmute();
  await note('muted ${call.muted}');
  await call.setSpeaker(!camera);
  await note('loudspeaker ${call.speaker}');
  await call.setSpeaker(camera);
  await note('loudspeaker ${call.speaker}');
  if (camera) {
    await call.switchCamera();
    await note('front camera ${call.frontCamera}');
    await call.switchCamera();
    await call.cameraOff();
    await note('camera ${call.cameraIsOn}');
    await call.cameraOn();
    await note('camera ${call.cameraIsOn}');
  }
  await note('look'); // the runner takes a picture, and on Android goes to the background
  for (var i = 0; i < 60 && (await ask('/mode'))['mode'] != 'back'; i++) {
    await wait(1);
    if (Platform.isIOS && i > 6) break;
  }
  await wait(3);
  await note('after the background: ${call.state.name}, camera ${call.cameraIsOn}');
  await pictures(call);
  await call.hangUp();

  await note('2. sara calls');
  aw.user.emit('aw-call', {'id': 'x1', 'video': false, 'by': 'sara', 'version': 1, 'key': 'KEY', 'people': {'sara': 'in', 'ali': 'ringing'}});
  await until(() => calls.current != null && shown.value?.id == 'x1');
  final second = calls.current!;
  await second.accept();
  await until(() => second.state != CallState.connecting);
  await note('connected: ${second.state.name}');
  await wait(1);
  await second.hangUp();

  if (Platform.isIOS) {
    await note('3. answered on the lock screen');
    const finger = MethodChannel('finger');
    await finger.invokeMethod<void>('answer');
    await until(() => calls.current?.id == 'x2');
    final third = calls.current!;
    await until(() => third.state != CallState.connecting);
    await note('connected: ${third.state.name}');
    await wait(1);
    await finger.invokeMethod<void>('hang up');
    await third.ended;
  }
  await note('done');
}
