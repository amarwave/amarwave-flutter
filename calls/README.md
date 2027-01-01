# AmarWave Calls for Flutter

Audio and video calls with [AmarWave](https://amarwave.com), for two people or a group, between apps and websites. AmarWave rings the others and carries the picture and sound. For Android and iPhone.

Open your app in the dashboard, then **Calls**, and turn on the switch. Then open **App Keys** and choose what the key of your server allows: audio calls only, or audio and video calls. Your server needs the two addresses of the [calls guide](https://amarwave.com/docs/calls-guide), the same as for a website.

## 1. Install

```bash
flutter pub add amarwave amarwave_calls
```

It needs Flutter 3.38 or newer.

**Android** — nothing to add. The package brings its own permissions and its service. Google Play asks what the microphone service is for: a call that goes on when the user leaves the app.

**iPhone** — `ios/Runner/Info.plist`:

```xml
<key>NSCameraUsageDescription</key>
<string>For video calls</string>
<key>NSMicrophoneUsageDescription</key>
<string>For calls</string>
<key>UIBackgroundModes</key>
<array><string>audio</string></array>
```

## 2. Your app

```dart
import 'package:amarwave/amarwave.dart';
import 'package:amarwave_calls/amarwave_calls.dart';
import 'package:flutter/material.dart';

// Make these once, when the app starts
final login = {'Authorization': 'Bearer $token'}; // the login of your user
final aw = AmarWave(AmarWaveConfig(
  appKey: 'YOUR_APP_KEY',
  userAuthEndpoint: 'https://example.com/broadcasting/user-auth',
  authHeaders: login,
));
final calls = AmarWaveCalls(aw, authEndpoint: 'https://example.com/call/auth', authHeaders: login);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  aw.connect();
  aw.signin();
  calls.onIncoming = (call) => showCall(call); // somebody calls me
  runApp(const MyApp());
}

class CallScreen extends StatelessWidget {
  const CallScreen(this.call, {super.key});
  final AmarWaveCall call;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: call, // draws again when something changes
        builder: (context, _) => call.state == CallState.incoming
            ? Column(children: [
                Text('${call.from} is calling'),
                TextButton(onPressed: call.accept, child: const Text('Answer')),
                TextButton(onPressed: call.reject, child: const Text('Decline')),
              ])
            : Column(children: [
                Expanded(child: CallView(call: call)),
                TextButton(
                    onPressed: call.muted ? call.unmute : call.mute,
                    child: Text(call.muted ? 'Unmute' : 'Mute')),
                TextButton(onPressed: call.hangUp, child: const Text('Hang up')),
              ]),
      );
}

// I call somebody. It throws a CallsException: no camera, not allowed, ...
final call = await calls.start(['karim'], video: true);
// Over
call.ended.then((reason) => closeCall());
```

`accept()` also throws a `CallsException` when the user does not allow the microphone.

## Calls

| | |
|---|---|
| `calls.start(to, video: true)` | Call one user or a group. Without `video`, a call with sound only |
| `calls.onIncoming = (call) {}` | Somebody calls |
| `calls.current` | The call that rings or runs in this app, or `null` |
| `calls.askPermissions()` | Ask for the microphone and camera, and on Android for notifications. Do it before the first call |

| One call | |
|---|---|
| `accept()`, `reject()`, `hangUp()` | Answer or leave |
| `mute()`, `unmute()`, `muted` | Own microphone |
| `cameraOn()`, `cameraOff()`, `cameraIsOn` | Own camera |
| `switchCamera()`, `frontCamera` | Front or back camera |
| `setSpeaker(on)`, `speaker` | Loudspeaker, or the small speaker at the ear. A headset is used by itself |
| `changeToVideo()` | Change an audio call to video. The others turn on their camera with `cameraOn()` |
| `add(to)` | Ring more people. A call of two becomes a group |
| `muteUser(id)`, `removeUser(id)`, `endForAll()` | Only for the user who started the call |
| `id`, `from`, `video`, `state`, `people`, `speaking`, `isMuted(id)`, `endReason` | What is going on |

`state` is `incoming`, `connecting`, `connected`, `reconnecting` or `ended`. A call is a `Listenable`: it tells each change.

| Widget | |
|---|---|
| `CallView(call:, name:)` | Everybody. `name` turns a user ID into a name |
| `CallVideo(call:, userId:)` | The picture of one user, for a design of your own. Its `child` is shown while there is no picture |

## In the background

The sound goes on when the user opens another app or locks the phone. The camera waits until your app is open again. Android shows a notification with a button to hang up. Change its words with `notification: CallNotification(title: 'Call', hangUp: 'Hang up', icon: 'ic_call')`; `icon` is an image in `res/drawable`. With `notification: null` Android may stop the call in the background.

When the user closes the app, the call ends for them.

## Ringing while the app is closed (Android)

The phone wakes up and rings, also when it is locked. The user sees who is calling, with Answer and Decline. AmarWave sends the message through [Beams](https://amarwave.com/docs/beams-phones), so your app needs Firebase and a phone that is linked to the user:

```dart
final beams = aw.beams(
    storage: MyStorage(), authEndpoint: 'https://example.com/beams/auth', authHeaders: login);
await beams.start(fcmToken, 'android');
await beams.setUser('karim');

calls.setNames({'sara': 'Sara Khan'}); // shown when the closed app rings; without it, the user ID
if (!await calls.canFillLockScreen()) calls.openLockScreenSettings(); // Android 14 and newer
```

When the user answers, your app opens and gets the call in `onIncoming`, already with the state `connecting`: show the call, not the question. Make `aw` and `calls` in `main()`, without waiting for the user. Over a locked phone your app can be seen until the call ends, so show only the call there.

Without `canFillLockScreen` the call rings as a notification. Change the words with `ringing: CallRinging(answer: 'Answer', decline: 'Decline')`; `ringing: null` turns it off.

Your own code for push messages also gets these messages. Leave out those with `data['amarwave_call']`. Google Play asks what the full screen permission is for: incoming calls. Android delivers nothing to an app that the user stopped with "Force stop", until it is opened again.

## Ringing while the app is closed (iPhone, beta)

The iPhone rings like a normal phone call, also when it is locked. AmarWave sends the message straight to Apple, without Firebase. You need a paid Apple developer account.

1. Create a key with "Apple Push Notifications service (APNs)" in your Apple account, and add it in the AmarWave dashboard under **Beams**, "Calls on iPhones".
2. In Xcode, under "Signing & Capabilities", add **Push Notifications**, and **Background Modes** with "Audio" and "Voice over IP".
3. iOS starts your app without a screen when the user answers behind the lock screen. Flutter must run then too. Change `ios/Runner/AppDelegate.swift`:

```swift
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  let engine = FlutterEngine(name: "main")

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    engine.run()
    GeneratedPluginRegistrant.register(with: engine)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
```

and `ios/Runner/SceneDelegate.swift`:

```swift
import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions
  ) {
    if let scene = scene as? UIWindowScene, let app = UIApplication.shared.delegate as? AppDelegate {
      let window = UIWindow(windowScene: scene)
      window.rootViewController = FlutterViewController(engine: app.engine, nibName: nil, bundle: nil)
      self.window = window
      window.makeKeyAndVisible()
    }
    super.scene(scene, willConnectTo: session, options: options)
  }
}
```

Then delete `UIMainStoryboardFile` and `UISceneStoryboardFile`, each with its `<string>Main</string>`, from `Info.plist`. Otherwise your app runs twice. An older project without `SceneDelegate.swift` needs nothing of this step.

4. Link the iPhone to the user, after `AmarWaveCalls()`:

```dart
await beams.start(null, 'ios'); // with a Firebase token in place of null, it also gets notifications
await beams.setUser('karim');
```

On an iPhone this ringing is also used while your app is open, so your own ring screen is not shown there. `onIncoming` comes after the user answered. Only when iOS cannot ring, as with "Do Not Disturb", the open app gets a call with the state `incoming` and rings itself. The simulator has no such ringing either.

`calls.setNames()` gives the names. `CallRinging(icon: 'phone')` is an image of your asset catalog. When a video call is answered on the lock screen, the camera starts when the user opens your app.

## Good to know

- Without the steps for ringing, a user rings only while your app is open and signed in.
- After 45 seconds the call is missed.
- While your app is open, it plays the ringtone itself.
- On a bad network the call comes back by itself. After 30 seconds without network it ends.
- How many people a call can have depends on your plan.
