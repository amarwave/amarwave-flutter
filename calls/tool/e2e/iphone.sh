#!/bin/bash
# Runs the app of app.sh in the simulator, with a real media server on this computer.
set -eo pipefail
here=$(cd "$(dirname "$0")" && pwd); cd "${RUNNER_TEMP:-/tmp}"
HOMEBREW_NO_AUTO_UPDATE=1 brew install --quiet livekit livekit-cli
if [ "$NET" = tcp ]; then # as in a network without UDP
  npm install --no-audit --no-fund puppeteer-core livekit-client > /dev/null
  livekit-server --dev --config-body 'rtc: {force_tcp: true, tcp_port: 7881}' > media.log 2>&1 &
else livekit-server --dev > media.log 2>&1 & fi
node "$here/server.mjs" >> server.log 2>&1 &
trap 'kill $(jobs -p) 2>/dev/null || true' EXIT
sleep 2
UDID=$(xcrun simctl list devices available -j | node -p "Object.entries(JSON.parse(require('fs').readFileSync(0)).devices).filter(([k]) => k.includes('iOS-18')).flatMap(([, d]) => d).filter((d) => d.name.startsWith('iPhone')).at(-1).udid")
xcrun simctl boot "$UDID" && xcrun simctl bootstatus "$UDID" > /dev/null
for _ in $(seq 30); do [ "$(sysctl -n vm.loadavg | awk '{print int($2)}')" -lt 10 ] && break; sleep 10; done # a new simulator is busy with itself, and its sound service then stops the app
echo "calm after $SECONDS s, load $(sysctl -n vm.loadavg)"
if [ "$NET" = tcp ]; then node "$here/sara.mjs" > sara.log 2>&1 &
else lk room join --url ws://localhost:7880 --api-key devkey --api-secret secret --identity sara --publish-demo test > sara.log 2>&1 & fi
id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Runner.app/Info.plist)
xcrun simctl install booted Runner.app
xcrun simctl privacy booted grant microphone "$id"
reports=~/Library/Logs/DiagnosticReports
hung() { grep -lq 'ReportRPCTimeout' $reports/Runner*.ips 2> /dev/null; } # the simulator's own sound service did not answer
for start in 1 2; do for try in 1 2 3; do
  cp server.log before.log
  echo "start $start, try $try after $SECONDS s, load $(sysctl -n vm.loadavg)"
  xcrun simctl launch --terminate-running-process booted "$id"
  for _ in $(seq 120); do
    hung && break
    [ "$(grep -c '^look' server.log)" = $start ] && [ ! -f shot-$start.png ] && xcrun simctl io booted screenshot shot-$start.png > /dev/null 2>&1
    [ "$(grep -cE '^(done|FAILED)' server.log)" = $start ] && break; sleep 1
  done
  hung && [ $try -lt 3 ] || break
  echo 'The sound service of the simulator hung. Again.'; cat server.log; cat before.log > server.log; rm $reports/Runner*.ips; sleep 30
done; done
for report in ~/Library/Logs/DiagnosticReports/Runner*.ips; do
  [ -f "$report" ] && node "$here/crash.mjs" "$report" || echo 'no crash'
done
cat server.log; grep 'selected ICE candidate pair' media.log | grep '"participant": "ali"' | grep -oE '"localProtocol": "[a-z]+"' | sort | uniq -c; tail -5 sara.log; tail -15 media.log | cut -c1-300
xcrun simctl spawn booted log show --last 3m --style compact --predicate 'process == "Runner" AND (eventMessage CONTAINS "AmarWave" OR eventMessage CONTAINS "flutter:" OR messageType == fault)' | cut -c1-300 | tail -40
[ "$(grep -c '^done' server.log)" = 2 ]
[ "$(grep -c '^state connected' server.log)" = 6 ]
[ "$(grep -c '^ended: hung up' server.log)" = 6 ]
[ "$(grep -c '^pictures of sara: many' server.log)" = 4 ]
[ "$(grep 'selected ICE candidate pair' media.log | grep '"participant": "ali"' | grep -oE '"localProtocol": "[a-z]+"' | sort -u)" = "\"localProtocol\": \"${NET:-udp}\"" ] # the calls really went this way
echo ALL PASSED
