# Changelog

All notable changes to the AmarWave Dart/Flutter SDK will be documented in this file.

## 1.7.0

- Audio and video calls, with the new package [`amarwave_calls`](https://pub.dev/packages/amarwave_calls).
- `beams.start(null, 'ios')`: an iPhone that only rings for calls needs no Firebase token.
- New: `apiUrl`, the address of the HTTP API.

## 1.6.0

- The client never gives up. Before, it stopped after 5 failed tries and stayed offline. `maxRetries` still sets a limit; its default is now 0, no limit.
- New: `checkConnection()`. Call it when the app is opened again and when the network changed, to come back at once. See the README.
- A dead connection is noticed after about 40 seconds. Before, it took up to 150 seconds. The defaults are now `activityTimeout` 25 and `pongTimeout` 15 seconds.
- New: `connectTimeout`, 20 seconds. Connecting, or asking your auth endpoint, no longer waits forever on a bad network.
- The login of a private channel and the user sign-in are tried again when your server cannot be reached or answers 5xx, 408 or 429. A refusal, such as 403, is final.
- The wait between tries is partly random, so that not everybody comes back at the same moment.

## 1.5.0

- New: `subscriptionCount` and the event `subscription_count` on a channel, the live number of subscribers. Turn it on in the settings of your app.
- New: `aw.user.watchlist` tells which users are online, with the events `online` and `offline`. Your server says whom a user may watch.

## 1.4.0

- New: `beams.opened()` tells AmarWave that somebody opened a notification. You see the numbers in the dashboard.
- New for Android: `beams.delivered()` tells that a notification arrived while the app is open.

## 1.3.0

- New: `aw.signin()` says which user is on the connection, and `aw.user` gets the events your server sends to this user.
- New: when your server disconnects the user, the client stays away until `connect()`.
- New: cache channels tell `cache_miss` when there is no last event.

## 1.2.1

- Fix: without `cluster` the client now connects to amarwave.com. Before, it tried `localhost`. For a local server set `wsHost`.
- Fix: `wsHost` now wins over `cluster`, also when it is `'localhost'`, and the HTTP API uses the same host. Set `apiHost` if your API has another host.

## 1.2.0

- New: Beams, push notifications for your app through your own Firebase project. See `aw.beams()`.

## 1.1.1

- Fix: TLS (`wss://` and `https://`) is now on by default. Before, a client without `forceTLS: true` tried plain `ws://` and could not connect to amarwave.com.
- TLS is off by default only for a local server: `localhost`, `*.localhost`, `127.x.x.x`, `::1`, `10.x.x.x`, `172.16.x.x` to `172.31.x.x` and `192.168.x.x`.
- Do you connect to a public host without TLS? Set `forceTLS: false`. Your own `true` or `false` always wins.

## 1.1.0

- Presence channels: `members`, `memberCount` and `me` now work, with the events `member_added` and `member_removed`.
- `sendClientEvent` sends a client event on a private or presence channel.
- After a lost connection, the package gets the events it missed.

## 1.0.6

- Release workflow fix. No API changes.

## 1.0.5

- Maintenance release. No API changes.

## 1.0.4

- Fix: `publish()` now correctly uses `https://` for the cloud cluster — port 443
  implied TLS but scheme was derived from `forceTLS` only, causing all publish calls
  to cloud clusters to fail with `http://amarwave.com:443/...`.

## 1.0.3

- Remove `wssPort` override row from config table — cluster handles everything.

## 1.0.2

- Remove all self-hosted / `cluster: 'local'` references — cloud-only platform.
- Remove `wsHost`/`wsPort` rows from config table (cloud cluster resolves everything).
- Simplified docs: only `cluster: 'default'` needed to connect.

## 1.0.1

- Remove `wsHost`/`wsPort` from all examples — use `cluster: 'default'` instead.
- README config table updated: `cluster` listed as primary option.

## 1.0.0

- Initial stable release.
- WebSocket connection with exponential-backoff reconnect.
- Public, private (`private-`), and presence (`presence-`) channel support.
- Client-side HMAC-SHA256 auth via `appSecret` (dev/testing only).
- Server-side channel auth via configurable `authEndpoint`.
- `AmarWavePresenceChannel` with live `members` map, `memberCount`, and `me`.
- `channel.publish()` with pre-subscription queue (calls buffered until subscribed).
- Named cluster support (`cluster: 'default'` / `'eu'` etc.) — auto-resolves host and port.
- Ping/pong keepalive with configurable `activityTimeout` and `pongTimeout`.
- `connection.bind()` for lifecycle events (`connected`, `disconnected`, `state_change`, `error`).
- Full `AmarWaveConnection` proxy with `socketId` and `state` accessors.
