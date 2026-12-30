# AmarWave Flutter / Dart SDK

Official Dart/Flutter client SDK for [AmarWave](https://github.com/amarwave/amarwave-flutter) — the real-time WebSocket platform.

## Installation

Add to your `pubspec.yaml`:

```yaml
dependencies:
  amarwave:
    path: ../sdk/flutter   # local path during development
    # OR from pub.dev once published:
    # amarwave: ^1.0.0
```

## Quick Start

```dart
import 'package:amarwave/amarwave.dart';

void main() {
  final aw = AmarWave(
    const AmarWaveConfig(
      appKey: 'YOUR_APP_KEY',
      cluster: 'default',   // resolves amarwave.com automatically
    ),
  );

  aw.connection.bind('connected', (_) {
    print('Connected! Socket ID: ${aw.connection.socketId}');
  });

  final ch = aw.subscribe('public-chat');

  ch.bind('message', (data) {
    print('New message: $data');
  });

  aw.connect();
}
```

## Configuration

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `appKey` | `String` | required | Your AmarWave application key |
| `cluster` | `String?` | `'default'` | Named cluster — auto-resolves host/port (`'default'`, `'eu'`, `'us'`, `'ap1'`, `'ap2'`) |
| `wsHost` | `String?` | amarwave.com | Your own WebSocket host. The API uses it too, unless you set `apiHost` |
| `appSecret` | `String?` | `null` | App secret for client-side HMAC auth |
| `forceTLS` | `bool` | `true` | Use `wss://` and `https://`. Off by default only for a [local server](#local-development) |
| `authEndpoint` | `String` | `'/broadcasting/auth'` | Server-side auth endpoint |
| `authHeaders` | `Map<String,String>` | `{}` | Extra auth request headers |
| `reconnectDelay` | `Duration` | `1s` | Base reconnect delay |
| `maxReconnectDelay` | `Duration` | `30s` | Max reconnect delay |
| `maxRetries` | `int` | `0` | Max retries. `0` never gives up |
| `activityTimeout` | `Duration` | `25s` | Ping inactivity timeout |
| `pongTimeout` | `Duration` | `15s` | Pong wait timeout |
| `connectTimeout` | `Duration` | `20s` | How long connecting, or one request to your auth endpoint, may take |
| `disableStats` | `bool` | `false` | Disable usage stats in pings |

## Local development

TLS (`wss://` and `https://`) is on by default. So this code works the same on `localhost` and in production:

```dart
final aw = AmarWave(const AmarWaveConfig(appKey: 'YOUR_APP_KEY', cluster: 'default'));
```

What counts is the server that you connect to, not where your app runs. TLS is off by default only for a server on your own PC or network:

- `localhost`, and names that end with `.localhost`
- `127.x.x.x` and `::1`
- `10.x.x.x`, `172.16.x.x` to `172.31.x.x` and `192.168.x.x`

```dart
final aw = AmarWave(const AmarWaveConfig(
  appKey: 'YOUR_APP_KEY',
  wsHost: '10.0.2.2', // your PC, seen from the Android emulator
  wsPort: 3001,
));
```

For any other server without TLS, also a name like `mypc.local`, set `forceTLS: false`. Your own `true` or `false` always wins.

iOS and Android have their own rules for a local server without TLS. Flutter's documentation says that they are not used for connections that Dart opens itself. If your app still cannot connect, allow it like this:

**iOS** has its own rule. Its App Transport Security blocks plain connections, and since iOS 17 also those to IP addresses. Add this to `Info.plist`:

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
</dict>
```

**Android** blocks plain connections by default from Android 9 (API level 28). Allow only your PC. Make `res/xml/network_security_config.xml`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">10.0.2.2</domain>
    </domain-config>
</network-security-config>
```

Then add `android:networkSecurityConfig="@xml/network_security_config"` to `<application>` in `AndroidManifest.xml`. In the Android emulator, `10.0.2.2` is your PC. For a real phone, write the network address of your PC.

An app that connects to amarwave.com needs none of this.

## Channel Types

### Public Channel

No authentication required.

```dart
final ch = aw.subscribe('public-chat');
ch.bind('message', (data) => print(data));
```

### Private Channel

Requires HMAC auth. Either set `appSecret` in config (client-side, **not for production**) or configure an `authEndpoint` on your backend.

```dart
final ch = aw.subscribe('private-orders');
ch.bind('order-placed', (data) => print(data));
```

### Presence Channel

Like private channels, but also tracks which members are subscribed.

```dart
final lobby = aw.subscribe('presence-lobby') as AmarWavePresenceChannel;

lobby.bind('subscribed', (_) {
  print('Members: ${lobby.memberCount}');
  print('All members: ${lobby.members}');
});

lobby.bind('member_added', (member) {
  print('Joined: ${member['user_id']}');
});

lobby.bind('member_removed', (member) {
  print('Left: ${member['user_id']}');
});

lobby.sendClientEvent('typing', {'on': true});
lobby.bind('client-typing', (data) => print(data));
```

`sendClientEvent` sends to the other members without your server. It works on `private-` and `presence-` channels and gives `false` when you are not subscribed yet.

After a lost connection the package joins your channels again and gets the events it missed. AmarWave keeps about the last 500 events of a channel, for up to 24 hours.

## Publishing Events

Events can be published via the HTTP API. This works from both client and server.

### Via channel reference

```dart
final ch = aw.subscribe('public-chat');
await ch.publish('message', {'user': 'Alice', 'text': 'Hello!'});
```

### Via top-level shortcut

```dart
await aw.publish('public-chat', 'message', {'user': 'Alice', 'text': 'Hello!'});
```

Publishing is queued automatically before subscription confirmation and flushed once the server confirms the subscription.

## Connection Lifecycle Events

Bind on `aw.connection` or directly on `aw`:

```dart
aw.connection.bind('connected', (_) => print('Connected'));
aw.connection.bind('disconnected', (_) => print('Disconnected'));
aw.connection.bind('connecting', (_) => print('Connecting...'));
aw.connection.bind('failed', (_) => print('Gave up')); // only with maxRetries
aw.bind('error', (err) => print('Error: $err'));
```

## Bad network

After a lost connection the package connects again by itself and never gives up. The wait grows from 1 to 30 seconds and is partly random. Then it subscribes again, signs the user in again and gets the events it missed. A dead connection is noticed after about 40 seconds.

This package is plain Dart, so it does not see your app. Tell it when the app is opened again and when the network changed, and it comes back at once:

```dart
// Flutter 3.13 or newer. Keep it as long as the client.
final lifecycle = AppLifecycleListener(onResume: aw.checkConnection);

// Optional, with the package connectivity_plus
Connectivity().onConnectivityChanged.listen((_) => aw.checkConnection());
```

A phone may stop the connection of an app in the background. No package can prevent that. The app gets what it missed when it is opened again; use [Beams](#beams-push-notifications) for messages that must arrive while it is closed.

A channel or `aw.user` gets `error` when your auth endpoint cannot be reached; the package asks again. Only a refusal, such as 403, is final.

## Beams: push notifications

Notifications arrive also when the app is closed. They go through your own Firebase project. First upload its key file in the AmarWave dashboard under **Beams**; the [guide](https://amarwave.com/docs/beams-phones) shows each step.

```dart
class PhoneStorage implements BeamsStorage {
  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String? value) async {
    final prefs = await SharedPreferences.getInstance();
    value == null ? await prefs.remove(key) : await prefs.setString(key, value);
  }
}

final aw    = AmarWave(const AmarWaveConfig(appKey: 'YOUR_APP_KEY'));
final beams = aw.beams(storage: PhoneStorage());

await FirebaseMessaging.instance.requestPermission();
final token = await FirebaseMessaging.instance.getToken();
if (token != null) {
  await beams.start(token, Platform.isIOS ? 'ios' : 'android');
  await beams.addInterest('news');
}

// Link the phone to a user. Your server confirms it.
// aw.beams(storage: ..., authEndpoint: 'https://your-site.com/beams/auth', authHeaders: {'Authorization': 'Bearer $login'})
// await beams.setUser('user-123');
```

Call `start` each time the app starts, and when Firebase gives a new token. Send from your server, never from the app.

### See who opened a notification

The dashboard shows how many people opened each notification when your app tells it:

```dart
// The app was in the background
FirebaseMessaging.onMessageOpenedApp.listen((message) => beams.opened(message.data));
// The tap started the app
final message = await FirebaseMessaging.instance.getInitialMessage();
if (message != null) beams.opened(message.data);

// Optional, Android: a notification that arrived while the app is open
FirebaseMessaging.onMessage.listen((message) => beams.delivered(message.data));
```

## Disconnect

```dart
aw.disconnect();
```

This stops all reconnect attempts and closes the WebSocket cleanly.

## Unsubscribe

```dart
aw.unsubscribe('public-chat');
```

## Global Event Listener

Listen to every event on a channel:

```dart
ch.bindGlobal((event, data) => print('Event: $event, Data: $data'));
```

## Send to one user

```dart
aw.user.bind('signed_in', (user) => print('Signed in ${user['id']}'));
aw.user.bind('new-order', (order) => print(order));
aw.user.bind('error', (message) => print('Sign-in failed: $message'));
aw.signin();
```

The sign-in uses `userAuthEndpoint` in `AmarWaveConfig`, a full address on your server, with `authHeaders`. Your server answers with `{"auth": "...", "user_data": "..."}`; the AmarWave server packages make this for you with `authenticateUser`. See [Users](https://amarwave.com/docs/users).

After a reconnect the package signs in again and gets the events it missed. Use `aw.connect()` to come back after your server disconnected the user.

## Online status

Your server gives the IDs of up to 100 users in `watchlist` when it confirms the sign-in. The app first learns who of them is online, then every change.

```dart
aw.user.watchlist.bind('online', (ids) => print('Online: $ids'));
aw.user.watchlist.bind('offline', (ids) => print('Offline: $ids'));
aw.signin();
```

`aw.user.watchlist.online` has the IDs that are online now. See [Online Status](https://amarwave.com/docs/online-status).

## Live subscriber count

Turn on "Live subscriber count" in the settings of your app.

```dart
final live = aw.subscribe('live-match');
live.bind('subscription_count', (count) => print('$count watching now'));
```

It counts connections and works on all channels except presence channels. See [Live Subscriber Count](https://amarwave.com/docs/live-count).

## Cache channels

Put `cache-` in front of a channel name, or `private-cache-` and `presence-cache-`. AmarWave keeps the last event for 30 minutes, and a new subscriber gets it at once. If there is none, you get `cache_miss`.

```dart
final price = aw.subscribe('cache-price');
price.bind('update', (data) => print(data));
price.bind('cache_miss', (_) => print('No price yet'));
```

## Server-Side Auth Endpoint

For private/presence channels in production, implement an auth endpoint on your backend:

```
POST /broadcasting/auth
Body: { "socket_id": "...", "channel_name": "private-orders" }
Response: { "auth": "<appKey>:<hmac_signature>" }
```

The PHP SDK ships with `authenticate()` and `authenticatePresence()` helpers for this.

## License

MIT
