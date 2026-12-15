#!/bin/bash
set -eu
cd "$(dirname "$0")"
engine="$PWD/build/Zapret.app/Contents/MacOS/utunws"
export TEST_ZAPRET_ENGINE="$engine"
test "$(shasum -a 256 "$engine" | cut -d' ' -f1)" = a9661969ff6fe401f764559102d13a58f04d226633080a080067510f946a9ef0
mkdir -p build/verify
cp Resources/{*.txt,Packets/*.bin,Profiles/*.conf} build/verify/
cd build/verify
count=0
for f in general*.conf; do
  { printf '%s\n' --dry-run; cat "$f"; } > check.cfg
  if ! "$engine" @check.cfg >check.log 2>&1 || ! grep -q 'parameters verified' check.log; then
    echo "$f"; tail -5 check.log; continue
  fi
  count=$((count+1))
done
echo "$count/24"
test "$count" = 24
cd ../..
bash embed.sh
swiftc -D ENGINE_TEST -module-cache-path build/cache Command.swift Strategy.swift Updates.swift build/Embedded.swift EngineTests.swift -o build/checkEngine
build/checkEngine
mkdir -p build/service-test/Contents/MacOS
testbin=build/service-test/Contents/MacOS
cp build/Zapret.app/Contents/MacOS/{ZapretEngine,utunws} "$testbin/"
swiftc -D SERVICE_TEST -module-cache-path build/cache Setup.swift Command.swift Strategy.swift Service.swift Helper.swift build/Embedded.swift ServiceTests.swift -o "$testbin/check"
codesign --force --options runtime -s - "$testbin/check"
"$testbin/check"
