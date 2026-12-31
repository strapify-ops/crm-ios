#!/bin/bash
# On the MacBook. The simulators must be running already; this never starts or stops one.
#   check.sh build <simulator id>                            builds the test copy, once per change
#   check.sh run <simulator id> <port> Class/test ...        runs checks against the test CRM on that port
#   CRM_APP=<bundle id> check.sh run ...                     the same with another installed app, such as the version before
# Pictures and the full log: /tmp/crm-check/<simulator id>
set -u
cd "$(dirname "$0")" && export PATH=/opt/homebrew/bin:$PATH
what=$1 id=$2
if [ "$what" = build ]; then
  xcodegen generate -q && xcodebuild build-for-testing -project Shell.xcodeproj -scheme Shell \
    -destination "platform=iOS Simulator,id=$id" -derivedDataPath build 2>&1 | grep -E 'error:|warning: .*/App/|TEST BUILD' | sort -u
  exit
fi
port=$3; shift 3
dir=/tmp/crm-check/$id; mkdir -p "$dir"; rm -rf "$dir/push-now" "$dir/result.xcresult"
only=(); for t in "$@"; do only+=("-only-testing:ShellUITests/$t"); done
# A check asks for a notification by writing the ticket's name into push-now.
( while :; do
    if [ -s "$dir/push-now" ]; then
      ticket=$(cat "$dir/push-now"); rm "$dir/push-now"
      curl -s "http://localhost:$port/__push/$ticket?__test=1" > "$dir/push.apns" && xcrun simctl push "$id" test.crmshell.new "$dir/push.apns" > /dev/null
    fi
    sleep 0.3
  done ) & pusher=$!
# The lock checks need Face ID (or Touch ID) set up in the simulator; it is left as it was found.
enrolled=com.apple.BiometricKit.enrollmentChanged was=1
face() { xcrun simctl spawn "$id" notifyutil -s $enrolled "$1" > /dev/null; xcrun simctl spawn "$id" notifyutil -p $enrolled > /dev/null; }
case "$*" in *LockChecks*) was=$(xcrun simctl spawn "$id" notifyutil -g $enrolled | awk '{print $2}'); [ "$was" = 1 ] || face 1;; esac
TEST_RUNNER_CRM_PORT=$port TEST_RUNNER_CRM_APP=${CRM_APP:-} xcodebuild test-without-building -xctestrun build/Build/Products/*.xctestrun \
  -destination "platform=iOS Simulator,id=$id" -derivedDataPath "build/run-$id" -resultBundlePath "$dir/result.xcresult" "${only[@]}" > "$dir/log" 2>&1
kill $pusher 2>/dev/null
[ "$was" = 1 ] || face "${was:-0}"
grep -E '^CHECK|error:|TEST EXEC|Test Case.*(passed|failed)' "$dir/log" | cut -c1-420
