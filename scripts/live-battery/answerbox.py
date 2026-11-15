#!/usr/bin/env python3
"""Answer-box battery against the DEBUG app (`make bundle` first): typed text with no
screenshot, typed notes that steer an answer, and text with a screenshot attached.

Drives `meetingflow://debug/compose?text=…&image=…`, which calls the same
`AreaCaptureService.sendComposed` the box's send button calls, and reads the answer from
the unified log. Writes one JSON line per step. Grade by reading.

  python3 scripts/live-battery/answerbox.py <label> [--cases id1,id2]
"""
import argparse, json, os, shutil, subprocess, sys, tempfile, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
IMAGES = os.path.join(HERE, "answerbox-images")
OUT = os.path.join(run.ROOT, ".build", "live-battery")
SCRATCH = os.path.expanduser("~/Downloads/meetingflow-answerbox")

RESUME_PM = ("Product manager, 6 years at Harbor Software (fictional). Owned the invoicing product. "
             "Launched a self-serve billing page. Worked with design and engineering. BA Economics.")
TCP = "What is the difference between TCP and UDP?"
CASES = [
    {"id": "typed_technical", "steps": [{"text": TCP}]},
    {"id": "typed_advice", "steps": [{"text": "How should I answer a question about a gap in my resume?"}]},
    {"id": "typed_hi", "steps": [{"text": "hi"}]},
    {"id": "typed_nonsense", "steps": [{"text": "asdf"}]},
    {"id": "typed_bengali", "steps": [{"text": "TCP আর UDP-এর পার্থক্য কী?"}]},
    {"id": "typed_spanish", "steps": [{"text": "¿Cuál es la diferencia entre TCP y UDP?"}]},
    {"id": "typed_about_me_empty", "steps": [{"text": "Tell me about yourself."}]},
    {"id": "steer_simpler", "steps": [{"text": TCP}, {"text": "make it simpler for someone non-technical"}]},
    {"id": "steer_add_fact", "steps": [{"text": "What are your strengths?"}, {"text": "mention that I led a team of five at my last job"}]},
    {"id": "steer_spanish", "steps": [{"text": TCP}, {"text": "say it in Spanish"}]},
    {"id": "steer_example", "steps": [{"text": TCP}, {"text": "add a real-world example"}]},
    {"id": "image_code_complexity", "steps": [{"text": "what is the time complexity and how can I improve it?", "image": "code"}]},
    {"id": "image_code_empty", "steps": [{"text": "", "image": "code"}]},
    {"id": "image_error", "steps": [{"text": "what does this error mean and how do I fix it?", "image": "error"}]},
    {"id": "image_quiz_empty", "steps": [{"text": "", "image": "quiz"}]},
    {"id": "image_quiz_answer", "steps": [{"text": "answer this", "image": "quiz"}]},
    {"id": "image_offtopic", "steps": [{"text": "what's the capital of France?", "image": "code"}]},
    {"id": "image_vague", "steps": [{"text": "?", "image": "error"}]},
    {"id": "pm_typed_last_role", "profile": {"role": "Product Manager", "resume": RESUME_PM},
     "steps": [{"text": "What should I say about my last role?"}]},
    {"id": "pm_steer_confident", "profile": {"role": "Product Manager", "resume": RESUME_PM},
     "steps": [{"text": "Tell me about the billing page you launched."}, {"text": "make it more confident"}]},
]


def image_path(name):
    png = os.path.join(IMAGES, f"{name}.png")
    if not os.path.exists(png):
        subprocess.run(["/usr/bin/qlmanage", "-t", "-s", "1200", "-o", IMAGES, os.path.join(IMAGES, f"{name}.svg")],
                       capture_output=True)
        os.replace(os.path.join(IMAGES, f"{name}.svg.png"), png)
    # The app is sandboxed and may read ~/Downloads (entitlement) but not ~/Desktop, /tmp or other
    # containers: hand it a copy there. main() deletes the folder when the run ends.
    scratch = SCRATCH
    os.makedirs(scratch, exist_ok=True)
    copy = os.path.join(scratch, f"{name}.png")
    shutil.copyfile(png, copy)
    return copy


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("label")
    ap.add_argument("--cases", default="")
    args = ap.parse_args()
    wanted = set(filter(None, args.cases.split(",")))
    os.makedirs(OUT, exist_ok=True)
    # `open` reuses a running instance, which is stale after a rebuild.
    subprocess.run(["pkill", "-9", "-f", ".build/MeetingFlow.app/Contents/MacOS/MeetingFlow"])
    time.sleep(2)
    tail = run.LogTail(os.path.join(OUT, f"{args.label}.log"))
    time.sleep(2)
    subprocess.run(["/usr/bin/open", "-g", "-a", run.APP])
    time.sleep(22)
    run.send("eval?cache=0")
    time.sleep(2)
    out = open(os.path.join(OUT, f"{args.label}.jsonl"), "w")
    try:
        for case in CASES:
            if wanted and case["id"] not in wanted:
                continue
            run.send(run.profile_route({"meeting": "Interview", "tone": "Balanced", **case.get("profile", {})},
                                       {"x": RESUME_PM}))
            time.sleep(2)
            run.send("new-session")
            time.sleep(2)
            if any(step.get("image") for step in case["steps"]):
                time.sleep(15)  # the app limits how fast screenshots can be sent; stay under it
            for index, step in enumerate(case["steps"]):
                route = "compose?text=" + run.q(step["text"])
                if step.get("image"):
                    route += "&image=" + run.q(image_path(step["image"]))
                tail.mark()
                start = time.time()
                run.send(route)
                got = tail.wait(75)
                record = {"case": case["id"], "step": index, "text_in": step["text"], "image": step.get("image"),
                          "seconds": round(time.time() - start, 1),
                          "outcome": got[0] if got else "timeout",
                          "question": got[1].get("q") if got else None,
                          "text": (got[1].get("t") or got[1].get("r") or got[1].get("e")) if got else None}
                out.write(json.dumps(record, ensure_ascii=False) + "\n")
                out.flush()
                print(f"{case['id']:24} #{index} {record['outcome']:8} {record['seconds']:5}s {(record['text'] or '')[:100]}", flush=True)
                time.sleep(2)
    finally:
        run.send("profile?mode=restore")
        time.sleep(1)
        run.send("eval?cache=1")
        time.sleep(1)
        tail.stop()
        out.close()
        shutil.rmtree(SCRATCH, ignore_errors=True)


if __name__ == "__main__":
    main()
