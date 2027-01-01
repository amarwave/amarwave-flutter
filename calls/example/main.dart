import 'package:amarwave/amarwave.dart';
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:flutter/widgets.dart';

// Your server checks the login of your user on both addresses.
final aw = AmarWave(const AmarWaveConfig(
  appKey: 'YOUR_APP_KEY',
  userAuthEndpoint: 'https://example.com/broadcasting/user-auth',
));
final calls = AmarWaveCalls(aw, authEndpoint: 'https://example.com/call/auth');
final shown = ValueNotifier<AmarWaveCall?>(null);

void show(AmarWaveCall call) {
  shown.value = call;
  call.ended.then((reason) => shown.value = null);
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  aw.connect();
  aw.signin();
  calls.onIncoming = show;
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: ValueListenableBuilder(
      valueListenable: shown,
      builder: (context, call, _) => call == null
          ? Button('Call Karim', () async => show(await calls.start(['karim'], video: true)))
          : CallScreen(call),
    ),
  ));
}

class CallScreen extends StatelessWidget {
  const CallScreen(this.call, {super.key});
  final AmarWaveCall call;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: call, // draws again when something changes
        builder: (context, _) => Column(children: [
          if (call.state == CallState.incoming) ...[
            Expanded(child: Center(child: Text('${call.from} is calling'))),
            Button('Answer', call.accept),
            Button('Decline', call.reject),
          ] else ...[
            Expanded(child: CallView(call: call)),
            Button(call.muted ? 'Unmute' : 'Mute', call.muted ? call.unmute : call.mute),
            Button('Hang up', call.hangUp),
          ],
        ]),
      );
}

class Button extends StatelessWidget {
  const Button(this.text, this.onTap, {super.key});
  final String text;
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        // Such as: the camera is not allowed for this app.
        onTap: () => onTap().catchError((Object e) => debugPrint('$e')),
        child: Padding(padding: const EdgeInsets.all(20), child: Text(text)),
      );
}
