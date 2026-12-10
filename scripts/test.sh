#!/bin/bash
# Prefer the selected toolchain. Standalone Command Line Tools can have
# a mismatched Testing.framework, so also support a user-local Swift Testing build.
set -eu
cd "$(dirname "$0")/../Packages/BroskiPersona"
developer=$(xcode-select -p)
version=$(swift --version | sed -n 's/.*Swift version \([0-9.]*\).*/\1/p' | head -1)
testing="${BRS_TESTING_DIR:-$HOME/Library/Developer/Broski/SwiftTesting-$version}/.build/debug"
if [[ -f "$testing/libTesting.dylib" && "$developer" == */CommandLineTools ]]; then
    exec swift test --disable-xctest --enable-swift-testing \
        -Xswiftc "-I$testing/Modules" -Xswiftc "-I$testing/_TestingInternals.build" \
        -Xswiftc -plugin-path -Xswiftc "$developer/usr/lib/swift/host/plugins/testing" \
        -Xlinker "-L$testing" -Xlinker -lTesting -Xlinker -rpath -Xlinker "$testing" "$@"
fi
exec swift test "$@"
