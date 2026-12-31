#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p .build
./Scripts/core.sh
swiftc -swift-version 5 -I .build/Core -L .build/Core -lMijiaCore -DUI_TEST Sources/*.swift Tests/Preview.swift -o .build/preview
.build/preview
