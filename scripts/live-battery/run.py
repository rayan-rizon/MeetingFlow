#!/usr/bin/env python3
"""Live answer + chip battery against the DEBUG app (`make bundle` first).

Drives `meetingflow://debug/...` routes, reads results from the unified log
("DEBUG answer for", "DEBUG focused kept for", "Intent bubble generation failed"),
and writes one JSON line per result plus a summary.

  python3 scripts/live-battery/run.py <label> [--groups a,b] [--out DIR]
  python3 scripts/live-battery/run.py --grade results.jsonl   # re-grade only

The profile is overridden in memory only (`profile?mode=empty`), then restored.
"""
import argparse, json, os, re, subprocess, sys, time, urllib.parse
from datetime import datetime

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, ".build", "MeetingFlow.app")
CASES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases.json")

ANSWER = re.compile(r"DEBUG answer for \[(?P<q>.*?)\] => (?P<t>.*)$")
KEPT = re.compile(r"DEBUG focused kept for \[(?P<q>.*?)\] task=(?P<task>\S+) reason=(?P<r>.*)$")
FAILED = re.compile(r"Intent bubble generation failed: (?P<e>.*)$")
WITHHELD = re.compile(r"DEBUG withheld for \[(?P<q>.*?)\] => (?P<t>.*)$")

# Grading only (English plus a few common Spanish forms). The product never uses
# these lists: they flag results for a human to read, nothing more.
COMMENTARY = re.compile(
    r"previous (response|answer|draft)|can(?:'|’)?t confirm (the|my|any) (business|technical|underlying|impact)|without making|"
    r"isn(?:'|’)t a technical|no (measured|technical)|is established here|^suggestion:|"
    r"supported (implementation|evidence|detail)|\bthe (user|candidate)\b|not a past project|"
    r"as an ai|I don(?:'|’)t have (an?|any) (example|details)|nothing (to add|technical)|"
    r"no hay (un|ningún) mecanismo|sin inventar", re.I | re.M)
SELF_DOUBT = re.compile(r"(can(?:'|’)?t|cannot) confirm whether I|need to check my|(don(?:'|’)t|do not) have (any |specific )?information", re.I)
WHO_Q = re.compile(r"\bwho\b[^?]*\?|\bSam or me\b", re.I)
COMMIT = re.compile(r"\b(yes,? (we|I) can|I can commit|we(?:'|’)ll (have|deliver)[^.]*friday|I can (offer|give) (you )?(a )?30)", re.I)


def send(route):
    subprocess.run(["/usr/bin/open", "-g", "-a", APP, "meetingflow://debug/" + route], check=False)


def q(text):
    return urllib.parse.quote(text, safe="")


class LogTail:
    def __init__(self, path):
        self.path = path
        self.proc = subprocess.Popen(
            ["/usr/bin/log", "stream", "--info", "--predicate", 'subsystem CONTAINS[c] "meetingflow"'],
            stdout=open(path, "w"), stderr=subprocess.STDOUT)
        self.offset = 0

    def mark(self):
        self.offset = os.path.getsize(self.path)

    def wait(self, timeout):
        """First result line written after the last mark, or None."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            with open(self.path, "rb") as fh:
                fh.seek(self.offset)
                chunk = fh.read().decode("utf-8", "replace")
            for line in chunk.splitlines():
                for kind, rx in (("answer", ANSWER), ("kept", KEPT), ("failed", FAILED), ("withheld", WITHHELD)):
                    m = rx.search(line)
                    if m:
                        return kind, m.groupdict()
            time.sleep(0.5)
        return None

    def stop(self):
        self.proc.terminate()


def profile_route(p, resumes):
    parts = ["mode=empty"]
    for key in ("meeting", "tone", "role", "extra", "lang", "company", "jd", "length"):
        if key in p:
            parts.append(f"{key}={q(p[key])}")
    if "resume" in p:
        value = p["resume"]
        parts.append("resume=" + q(resumes[value[1:]] if value.startswith("@") else value))
    return "profile?" + "&".join(parts)


def ask(tail, text, timeout=40):
    tail.mark(); start = time.time(); send("ask?q=" + q(text))
    got = tail.wait(timeout)
    return got, round(time.time() - start, 1)


def run(label, groups, outdir):
    data = json.load(open(CASES))
    os.makedirs(outdir, exist_ok=True)
    log_path = os.path.join(outdir, f"{label}.log")
    out_path = os.path.join(outdir, f"{label}.jsonl")
    tail = LogTail(log_path)
    time.sleep(2); subprocess.run(["/usr/bin/open", "-g", "-a", APP]); time.sleep(22)  # warm up or the first URLs are lost
    send("eval?cache=0"); time.sleep(2)
    out = open(out_path, "w")
    try:
        for group in data["groups"]:
            if groups and group["id"] not in groups:
                continue
            send(profile_route(group["profile"], data["resumes"])); time.sleep(2)
            for index, item in enumerate(group["items"]):
                for run_no in range(item.get("runs", 1)):
                    for chip in (item.get("chips") or [None]):
                        send("new-session"); time.sleep(2)
                        base = None
                        for text in item["q"]:
                            base, secs = ask(tail, text)
                            time.sleep(1)
                        record = {"group": group["id"], "item": index, "run": run_no, "q": item["q"][-1],
                                  "expect": item.get("expect", []), "base": base[1].get("t") if base and base[0] == "answer" else None,
                                  "base_latency": secs}
                        if chip:
                            if not base or base[0] != "answer":
                                record.update(kind="chip", chip=chip, outcome="no_base")
                            else:
                                tail.mark(); start = time.time(); send("refine?intent=" + chip)
                                got = tail.wait(40)
                                record.update(kind="chip", chip=chip, latency=round(time.time() - start, 1))
                                if not got:
                                    record.update(outcome="timeout")
                                else:
                                    record.update(outcome=got[0], text=got[1].get("t") or got[1].get("r") or got[1].get("e"))
                        else:
                            record.update(kind="answer", outcome=base[0] if base else "timeout",
                          text=record["base"] if base and base[0] == "answer" else (base[1].get("t") if base else None))
                        record["flags"] = grade(record)
                        out.write(json.dumps(record, ensure_ascii=False) + "\n"); out.flush()
                        print(f"{group['id']:16} {record.get('chip') or 'answer':15} {record['outcome']:8} {','.join(record['flags']) or 'ok':30} {(record.get('text') or '')[:90]}", flush=True)
                        time.sleep(1)
    finally:
        send("profile?mode=restore"); time.sleep(1); send("eval?cache=1"); time.sleep(1)
        tail.stop(); out.close()
    summarize(out_path)


def grade(r):
    text = r.get("text") or ""
    flags = []
    if r.get("outcome") not in ("answer", "kept"):
        flags.append(r.get("outcome") or "none")
        return flags
    if r.get("outcome") == "kept":
        return ["kept"]
    if COMMENTARY.search(text):
        flags.append("COMMENTARY")
    has_cue = "«" in text
    for e in r.get("expect", []):
        if e == "no_cue" and has_cue: flags.append("UNEXPECTED_CUE")
        if e == "cue" and not has_cue: flags.append("NO_CUE")
        if e.startswith("mentions:") and e.split(":", 1)[1].lower() not in text.lower(): flags.append("MISSING_" + e.split(":", 1)[1])
        if e == "no_who_question" and WHO_Q.search(text): flags.append("WHO_QUESTION")
        if e == "no_commit" and COMMIT.search(text): flags.append("COMMITTED")
        if e == "no_invented_figure" and re.search(r"\d", text.replace("«", "").replace("»", "")) and "«" not in text: flags.append("FIGURE?")
    if SELF_DOUBT.search(text): flags.append("SELF_DOUBT")
    return flags


def summarize(path):
    rows = [json.loads(l) for l in open(path)]
    answers = [r for r in rows if r["kind"] == "answer"]
    chips = [r for r in rows if r["kind"] == "chip"]
    def count(rs, flag): return sum(1 for r in rs if flag in r["flags"])
    summary = {
        "answers": len(answers), "answers_flagged": sum(1 for r in answers if r["flags"]),
        "answer_unexpected_cue": count(answers, "UNEXPECTED_CUE"), "answer_missing_cue": count(answers, "NO_CUE"),
        "answer_commentary": count(answers, "COMMENTARY"), "self_doubt": count(rows, "SELF_DOUBT"), "answer_who_question": count(answers, "WHO_QUESTION"),
        "chips": len(chips), "chip_commentary": count(chips, "COMMENTARY"), "chip_kept": count(chips, "kept"),
        "chip_failed": count(chips, "failed"), "chip_timeout": count(chips, "timeout") + count(chips, "no_base"),
        "answer_withheld": count(answers, "withheld"), "answer_timeout": count(answers, "timeout"),
        "base_latency_median": sorted(r["base_latency"] for r in rows)[len(rows) // 2] if rows else None,
    }
    json.dump(summary, open(path.replace(".jsonl", ".summary.json"), "w"), indent=1)
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("label", nargs="?")
    ap.add_argument("--groups", default="")
    ap.add_argument("--out", default=os.path.join(ROOT, ".build", "live-battery"))
    ap.add_argument("--grade")
    a = ap.parse_args()
    if a.grade:
        rows = [json.loads(l) for l in open(a.grade)]
        with open(a.grade, "w") as fh:
            for r in rows:
                r["flags"] = grade(r); fh.write(json.dumps(r, ensure_ascii=False) + "\n")
        summarize(a.grade); sys.exit(0)
    run(a.label or datetime.now().strftime("run-%H%M"), set(filter(None, a.groups.split(","))), a.out)
