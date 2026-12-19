import time,os,sys,subprocess,json,tempfile,uuid
from pathlib import Path
script=Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(prefix="NotchAI mock home ") as name:
    home=Path(name)
    (home/".claude").mkdir()
    old={"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"true"}]}]},"other":"preserve"}
    conf=home/".claude/settings.json"
    conf.write_text(json.dumps(old))
    def run(*args):
        subprocess.run([str(script),*args],env=dict(os.environ,HOME=str(home)),capture_output=True,check=True)
    run()
    run()
    shared=home/"Library/Application Support/NotchAI/LiveStudy/Shared"
    current=shared/"Current.json"
    for client,config in [("codex",home/".codex/hooks.json"),("claude",conf)]:
        entries=json.loads(config.read_text())["hooks"]["UserPromptSubmit"]
        assert len(entries)==(2 if client=="claude" else 1)
        cmd=entries[-1]["hooks"][0]["command"]
        trigger="$lecture" if client=="codex" else "/lecture"
        def send(msg,session="student-one",cwd=home):
            data={"hook_event_name":"UserPromptSubmit","cwd":str(cwd),"session_id":session,"prompt":msg}
            out=subprocess.run(["/bin/sh","-c",cmd],input=json.dumps(data),text=True,capture_output=True,check=True)
            return json.loads(out.stdout or "{}")
        def snapshot(text,lang="ko-KR",gen="abc",paused=False):
            current.write_text(json.dumps({"generation":gen,"language":lang,"excerpt":text,"paused":paused}))
        status=shared/"Recording.json"
        for src in [current,status]: src.unlink(missing_ok=True)
        assert not send("다른 대화")
        assert "3초 확인 후 녹음" in send(trigger)["reason"]
        assert not list(shared.glob(".lecture-on-*"))
        def report(state,age=0):
            status.write_text(json.dumps({"state":state,"timestamp":time.time()-age}))
        snapshot("보내면 안 되는 자막")
        for mode,word in [("idle","3초 확인 후 녹음"),("captionsOff","실시간 자막’만"),("muted","무음 녹음"),("example","예문 테스트"),("failed","시작되지"),("preparing","준비")]:
            report(mode)
            result=send(trigger)
            assert word in result["reason"] and result["decision"]=="block" and "hookSpecificOutput" not in result, result
            assert not list(shared.glob(".lecture-on-*"))
        report("ready",age=60)
        assert "3초 확인 후 녹음" in send(trigger)["reason"]
        snapshot("")
        for mode,word in [("quietMic","마이크"),("quietMac","맥 소리"),("noSpeech","입력 언어")]:
            report(mode)
            assert word in send(trigger)["reason"]
            assert word in send("방금 뭐래?")["reason"]
            assert "꺼짐" in send(trigger+" off")["reason"]
        report("ready")
        print("PASS",client,"recording absent, stale, paused, muted, starting, no sound and no speech")
        snapshot("한국어 원문")
        assert not send("질문")
        assert "켜짐" in send(trigger)["reason"]
        assert "한국어 원문" in send("이게 뭐야?")["hookSpecificOutput"]["additionalContext"]
        assert not send("이게 뭐야?",session="student-two")
        assert not send("질문",cwd=shared.parent/"v05"/client)
        snapshot("",paused=True)
        assert "일시 중지" in send("질문")["reason"]
        snapshot("English input","en-US")
        assert "English input" in send("지금은?")["hookSpecificOutput"]["additionalContext"]
        snapshot("do not include","en-US","next")
        assert not send("다음 강의")
        assert "켜짐" in send(trigger)["reason"]
        assert "꺼짐" in send(trigger+" off")["reason"]
        assert not send("꺼진 상태")
        print("PASS",client,"global hooks, bilingual context, pause/resume, isolation, off")
    run("--remove")
    assert json.loads(conf.read_text())==old
    assert not (shared/"lecture_hook.py").exists()
    print("PASS idempotent install, preserving existing config and removal")
