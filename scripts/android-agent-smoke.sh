#!/usr/bin/env bash
set -euo pipefail
for (( attempt=0; attempt<38; attempt++ )); do
    logs="$(adb logcat -d -s flutter:I chromium:E AndroidRuntime:E)"
    if [[ "$logs" == *OLLAMA_AGENT_SMOKE_PASS* ]]; then
        printf '%s\n' "$logs"
        exit 0
    fi
    if [[ "$logs" == *OLLAMA_AGENT_SMOKE_FAIL* ]]; then
        printf '%s\n' "$logs"
        exit 1
    fi
    sleep 4
done
adb logcat -d -s flutter:I chromium:E AndroidRuntime:E
exit 1
