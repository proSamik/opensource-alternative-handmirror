#!/bin/zsh
# ./test.sh                      checks how snaps are drawn
# ./test.sh "OBS Virtual Camera" also takes a snap and short recordings with that camera, then deletes them
# ./test.sh --all 10             records 10 seconds with every camera and the microphone, then deletes it
set -e
cd "${0:A:h}"
T=$(mktemp -d /private/tmp/eaglemirror-test.XXXXXX)
trap 'rm -rf "$T"; defaults delete eaglemirror-test >/dev/null 2>&1 || true' EXIT
swiftc -suppress-warnings -swift-version 5 -target "$(uname -m)-apple-macos14.4" Sources/Prefs.swift Sources/Framing.swift Sources/Camera.swift Sources/MultiCam.swift Tests/main.swift -o "$T/eaglemirror-test"
"$T/eaglemirror-test" "$T" "$@"
