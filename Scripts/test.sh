#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
/usr/bin/python3 -IB Tests/test_hub.py
/usr/bin/python3 -IB Tests/test_mcp.py
mkdir -p .build
swiftc -swift-version 5 Sources/FleetReader.swift Tests/FleetTests.swift -o .build/fleet-tests
.build/fleet-tests
swiftc -swift-version 5 Vendor/MijiaCore/SpecIndexCache.swift Tests/SpecIndexTests.swift -o .build/spec-cache-tests
.build/spec-cache-tests
./Scripts/core.sh
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -I .build/Core -L .build/Core -lMijiaCore)
swiftc $flags Sources/MiVault.swift Sources/MiBridge.swift Tests/MiCoreTests.swift -o .build/mi-core-tests
.build/mi-core-tests
swiftc $flags -DUI_TEST Sources/*.swift Tests/Preview.swift -o .build/preview
.build/preview
