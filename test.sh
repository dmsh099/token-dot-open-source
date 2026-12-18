#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -target "$(uname -m)-apple-macos14.0" -warnings-as-errors -typecheck Sources/*.swift
swiftc -target "$(uname -m)-apple-macos14.0" Sources/{Drawing,Widget,Usage,LiveFeed,Settings,Limits,Dashboard}.swift Tests/*.swift -o .build/check
.build/check "$@"
