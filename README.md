# NotchAI · 실시간 강의 자막

영어 강의를 들을 때 놓친 문장을 확인하려고 녹음을 멈추거나 영상 재생 위치를 되돌리곤 했습니다. NotchAI는 맥북 노치에 한국어 자막을 띄웁니다. 설명이 더 필요하면 쓰고 있던 Codex나 Claude Code 세션에서 방금 들은 내용을 물어볼 수 있습니다.

**Live Lecture 0.6.3** · A MacBook notch app for recording lectures, translating English into Korean and captioning Korean speech. Turn captions on mid-recording and ask about a passage in your current coding assistant session. [English quick start](docs/lecture.md)

## 강의를 들으면서

1. 노치에서 **맥 소리**, **강의실**, **에어팟** 중 하나를 고릅니다. 기본값은 영어 → 한국어입니다. 한국어 강의는 입력 언어를 **한국어**로 바꾸면 원문이 표시됩니다.
2. **실시간 자막**을 켜고 **3초 확인 후 녹음**을 누릅니다. 이미 녹음 중이라면 자막만 켜면 됩니다. 자막을 꺼도 같은 파일에 녹음이 이어집니다.
3. 필요할 때 **강의 상세 보기**에서 원문을 확인하거나 구간을 고정합니다. [강의 연결](docs/lecture.md#session-setup)을 설치했다면 Codex에서 `$lecture`, Claude Code에서 `/lecture`를 입력합니다.

예를 들어 내장 예문의 “What happens when we learn a second language?”를 듣다가 “여기서 제2언어 학습이 정체성과 어떤 관계인지 앞 문장과 연결해서 설명해 줘”라고 물을 수 있습니다.

| 녹음 방식 | 파일에 담기는 소리 | 실시간 자막 · 강의 연결 |
| --- | --- | --- |
| 맥 소리 | 스피커로 듣는 맥의 재생음 | 가능 |
| 강의실 | 직접 고른 마이크로 들어오는 현장 음성 | 가능 |
| 에어팟 | 에어팟으로 듣는 맥의 재생음 | 가능 |
| 무음 녹음 토글 | 스피커나 이어폰으로 내보내지 않는 맥의 재생음 | 꺼짐 |

맥 재생음은 Core Audio로 직접 받습니다. BlackHole 설치는 필요 없습니다. 녹음 중에는 노치에 경과 시간과 입력 레벨을 함께 표시합니다. 녹음 시작에 실패하면 확인할 때까지 경고가 남습니다.

![노치의 대기, 녹음 중, 녹음 실패 상태를 재현한 테스트 화면](docs/recording-states.png)

## 자막과 질문은 어떻게 처리하나요?

- **자막** · Apple Speech로 중간 인식 결과부터 표시하고 Apple Translation으로 번역합니다. 번역이 밀리면 가장 최근 대기 문장만 남깁니다. 한국어 입력은 번역을 건너뜁니다. 자막만 쓸 때는 별도 LLM이나 유료 API 키가 필요 없습니다.
- **저장** · 녹음 파일(`.m4a`)과 자막을 켠 구간의 시간 표시가 있는 확정 원문(`.live.txt`)을 맥에 저장합니다. 녹음 후 전체 전사에는 whisper.cpp를 쓸 수 있습니다.
- **질문** · 강의 모드를 켠 세션에서는 일반 메시지를 보낼 때마다 최근 원문 또는 고정한 구간이 함께 전달됩니다. 기본 길이는 1,600자입니다. 강의 연결은 녹음 파일을 보내지 않습니다. 해당 서비스의 계정 및 사용량 정책이 적용됩니다.
- **공유 범위** · 녹음과 외부 서비스로의 발췌 전송이 허용된 강의에서만 사용하세요. `$lecture off` 또는 `/lecture off`로 이후 첨부를 중지할 수 있습니다. 이전 대화에 들어간 내용은 그대로 남습니다.

## 소스에서 실행하기

노치가 있는 Apple Silicon 맥북, macOS 26 이상, Xcode와 [XcodeGen](https://github.com/yonaskolb/XcodeGen)이 필요합니다. 저지연 번역 경로는 macOS 26.4 이상에서 사용합니다.

```bash
brew install xcodegen cmake
xcodegen generate
scripts/run.sh
```

기존 NotchAI가 실행 중이면 녹음을 마치고 종료한 뒤 빌드하세요. 처음에는 입력에 맞는 권한과 음성 인식·번역 언어 팩을 확인하세요. 영어는 미국식과 영국식 중 고를 수 있습니다. **강의 상세 보기 → 예문 테스트**에서 마이크 없이 확인할 수 있습니다.

## 구현과 검증

| 살펴볼 부분 | 코드 |
| --- | --- |
| 오디오 저장과 자막 입력 분리, 작은 소리 보정 | [RecorderService](NotchAI/Services/RecorderService.swift) · [LiveAudio](NotchAI/Lecture/LiveAudio.swift) |
| 부분 인식과 확정 원문, 번역 대기열 | [LiveLecture](NotchAI/Lecture/LiveLecture.swift) |
| 최근 구간과 세션별 첨부 | [LectureBridge](NotchAI/Lecture/LectureBridge.swift) · [설치 스크립트](scripts/Install-Lecture.command) |
| 노치 조작과 강의 상세 보기 | [NotchControls](NotchAI/Lecture/NotchControls.swift) · [LecturePanel](NotchAI/Lecture/LecturePanel.swift) |

```bash
bash LiveTests/run.sh  # 강의 기능 회귀 테스트
scripts/run.sh test    # Xcode 단위 테스트
```

[강의 테스트](LiveTests/)는 합성 신호로 자막을 두 차례 켰다 꺼도 1.2초 오디오가 온전히 저장되는지 확인합니다. 모의 세션으로 발췌 범위, 세션 분리, 무음 녹음과 입력이 없을 때의 안내도 검사합니다. 실제 번역 속도와 정확도는 음질, 언어 팩, 기기에 따라 달라집니다.

## 더보기

더보기를 누르면 네 가지 도구가 한 화면에 열립니다. 음악 재생을 조작하면서 타이머를 확인하고, 최근 복사한 글과 파일 선반을 함께 쓸 수 있습니다. 타이머는 탭을 옮겨도 이어집니다. 복사 기록은 맥에 최대 12개까지 저장하며, 더보기 밖에서도 기록할지는 설정에서 바꿀 수 있습니다.

## 그 밖의 기능

오늘 할 일과 미리 알림, 주간 일정, 자주 가는 곳, Claude Code·Codex 작업 상태, [메뉴바 고양이](docs/system-monitor.md)를 함께 제공합니다. 일정과 바로가기 일부는 개인 작업 폴더 구조에 맞춰져 있습니다. 다른 환경에서는 [ScheduleService](NotchAI/Services/ScheduleService.swift)와 런처 설정을 확인하세요.

본체는 Swift 6, SwiftUI, AppKit으로 구현했습니다. 별도 타깃인 [NotchDesk](NotchDesk/)와 [LectureRecorder](LectureRecorder/)는 제공 기능이 다릅니다. 실시간 강의 기능은 **NotchAI** 타깃을 선택하세요.

[whisper.cpp](https://github.com/ggml-org/whisper.cpp) · [mediaremote-adapter](Vendor/mediaremote-adapter) · [RunCat Neo](https://github.com/runcat-dev/RunCatNeo) · [SystemInfoKit](https://github.com/Kyome22/SystemInfoKit) · [Stats](https://github.com/exelban/stats) · [라이선스 고지](THIRD_PARTY_NOTICES.md)

[정동근](https://github.com/donggeun6669-cyber)이 직접 기획하고 사용하며 검증하는 개인 프로젝트입니다. 구현에는 Claude Code와 Codex를 활용했습니다.
