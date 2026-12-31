#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Core
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -O -file-prefix-map "$PWD=." -debug-prefix-map "$PWD=." -parse-as-library \
  -emit-module -emit-library -static -module-name MijiaCore \
  -emit-module-path .build/Core/MijiaCore.swiftmodule Vendor/MijiaCore/*.swift -o .build/Core/libMijiaCore.a
