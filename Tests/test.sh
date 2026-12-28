#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/modules
tmp=$(mktemp -d "$PWD/.build/test.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cp Sources/*.swift Tests/{Simulator.swift,mock-cli} "$tmp/"
cd "$tmp"
chmod +x mock-cli
# Compile the controller without the SwiftUI view. Substitute simulated windows
# and the local fake CLI, with short polling intervals for deterministic tests.
sed '/^struct Room/,$d;s/1_200_000_000/1_000_000/g;s/AXUIElement/CFString/g;s/Summary.run(t)/Summary.run(t,executable:mockPath)/' Arena.swift > Controller.swift
sed -n '/^@MainActor func deliver/,$p' Desktop.swift | sed '/var restore:/,/^    for attempt/{ /^    for attempt/!d; }; /if attempt==2/,/^            }/d;s/AXUIElement/CFString/g;s/600_000_000/1_000_000/' >> Controller.swift
xcrun swiftc -D DEBATE_SIMULATION -module-cache-path "$PWD/../modules" Presets.swift Style.swift Provider.swift Engine.swift Simulator.swift Controller.swift Summary.swift -o tests
./tests
