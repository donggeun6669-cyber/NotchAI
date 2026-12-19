#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
s=NotchAI
mkdir -p test-out
sed '/^@MainActor @Observable/,$d' "$s/Lecture/LiveLecture.swift" > test-out/Text.swift
cat "$s/Services/SystemAudioCapture.swift" > test-out/Writer.swift
cat >> test-out/Writer.swift <<'SW'

enum RecorderService {
SW
sed -n '/nonisolated static func audioSettings()/,/^    }/p' "$s/Services/RecorderService.swift" >> test-out/Writer.swift
echo '}' >> test-out/Writer.swift
swiftc -swift-version 6 -parse-as-library -module-cache-path "$PWD/test-out/modules" "$s/Lecture/LiveAudio.swift" "$s/Lecture/LectureBridge.swift" "$s/Services/AudioDevices.swift" "$s/Services/AppPaths.swift" test-out/{Text,Writer}.swift LiveTests/Test.swift -o test-out/test
file="test-out/test-$(date +%s).mov"
dir=$(mktemp -d "$PWD/test-out/lecture.XXXXXX")
test-out/test "$file" "$dir"
/usr/bin/python3 LiveTests/check_sessions.py "$dir/student's study"
/usr/bin/python3 LiveTests/check_global.py ./scripts/Install-Lecture.command
bash LiveTests/check_documents.sh
