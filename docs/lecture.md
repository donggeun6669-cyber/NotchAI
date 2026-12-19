# Live Lecture · English quick start

Build the **NotchAI** target using the [repository instructions](../README.md). The interface is in Korean. Captions and translation use Apple frameworks and work independently of the optional CLI integrations.

## Try a lecture

1. Choose **맥 소리** for Mac playback, **강의실** for a microphone, or **에어팟** for Mac playback through AirPods. **무음 녹음** records muted playback and disables captions and Q&A.
2. Select **영어** for English speech with Korean translation, or **한국어** for Korean speech with Korean captions. Enable **실시간 자막** and click **3초 확인 후 녹음**. If recording has already started, just toggle captions.
3. Open **강의 상세 보기** to see the source text, retry translation or pin a passage with **구간 고정**. For a dry run before recording, choose **예문 테스트**. The built-in example uses synthesized speech.

Allow the relevant audio and speech permissions and install the language assets when prompted. Apple Speech produces provisional text that can change as the speaker continues. With English input, one translation can be in progress while the newest pending text replaces older pending text. On macOS 26.4 or later the app requests low-latency translation. The translation timer covers translation work only.

## Session setup

These optional steps connect existing **Codex CLI** and **Claude Code** sessions. Review [the installer](../scripts/Install-Lecture.command) before running it. It installs user-level skills and prompt hooks and backs up existing hook settings when changing them.

```bash
./scripts/Install-Lecture.command
./scripts/Install-Lecture.command --check
```

Review the hook in Codex with `/hooks`. If a running client has not picked up the changes, reopen it. Use a signed-in client that supports these hooks.

| Action | Codex CLI | Claude Code |
| --- | --- | --- |
| Enable in this session | `$lecture` | `/lecture` |
| Check status | `$lecture status` | `/lecture status` |
| Stop attaching excerpts | `$lecture off` | `/lecture off` |

With the mode on, ask a question such as “Which two ideas did the lecturer just contrast?” Each ordinary prompt in that session includes a recent or pinned excerpt when available. If there is no active recording, the hook asks you to start one. With captions off, enable them on the current recording.

## What leaves the Mac?

The bridge keeps local session state and recent text under `~/Library/Application Support/NotchAI/LiveStudy/`. You can select 600, 1,600 or 3,200 characters. The CLI receives text on prompt submission. The bridge does not stream audio to a model. Account usage and retention depend on your CLI and provider. Only share material you have permission to share.

Turn the mode off before switching topics. Disabling it does not erase earlier messages. To remove the user-level integration, run `./scripts/Install-Lecture.command --remove`.
