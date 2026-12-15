#!/usr/bin/env bash
set -euo pipefail

logs() { adb logcat -d -s flutter:I AndroidRuntime:E; }
services() { adb shell dumpsys activity services io.github.vmscvx.ollama_chat; }
wait_for_log() {
    for ((attempt=0; attempt<40; attempt++)); do
        local output
        output="$(logs)"
        if [[ "$output" == *OLLAMA_BACKGROUND_FAIL* ]]; then
            printf '%s\n' "$output"
            return 1
        fi
        if [[ "$output" == *"$1"* ]]; then return 0; fi
        sleep 1
    done
    logs
    return 1
}

wait_for_log OLLAMA_BACKGROUND_READY
initial="$(services)"
grep -q 'GenerationService' <<< "$initial"
grep -q 'isForeground=true' <<< "$initial"
adb shell input keyevent KEYCODE_SLEEP

locked="$(adb shell dumpsys power)"
if ! grep -Eq 'mWakefulness=Asleep|mWakefulness=Dozing|mInteractive=false' <<< "$locked"; then
    printf '%s\n' "$locked"
    exit 1
fi

wait_for_log OLLAMA_BACKGROUND_PASS
for ((attempt=0; attempt<10; attempt++)); do
    remaining="$(services)"
    if ! grep -q 'GenerationService' <<< "$remaining"; then
        logs
        exit 0
    fi
    sleep 1
done
printf '%s\n' "$remaining"
exit 1
