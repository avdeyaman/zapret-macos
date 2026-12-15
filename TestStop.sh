#!/bin/sh
# Exercise the exact cleanup function with disposable, unprivileged children.
set -eu
eval "$(sed -n '/^stop_child() {/,/^}/p' engine.sh)"
for mode in normal ignore; do
    if [ "$mode" = ignore ]; then
        /bin/sh -c 'trap "" TERM; exec sleep 15' &
    else
        sleep 15 &
    fi
    pid=$!
    sleep 0.1
    started=$(date +%s)
    stop_child
    if kill -0 "$pid" 2>/dev/null || [ "$(($(date +%s) - started))" -gt 3 ]; then
        echo "Stop failed: $mode" >&2
        exit 1
    fi
    echo "Stop OK: $mode"
done
