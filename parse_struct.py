import re

with open("Sources/MeetingFlow/UI/Main/OverlayView.swift", "r") as f:
    text = f.read()

text = re.sub(r'//.*', '', text)
text = re.sub(r'/\*.*?\*/', '', text, flags=re.DOTALL)
text = re.sub(r'"([^"\\]|\\.)*"', '""', text)

lines = text.split('\n')
level = 0
for i, line in enumerate(lines):
    for char in line:
        if char == '{': level += 1
        elif char == '}': level -= 1
        
    if "var body: some View" in line:
        print(f"Line {i+1} : {line.strip()} (Level {level})")

    if "private var responseHistoryList:" in line:
        print(f"Line {i+1} : {line.strip()} (Level {level})")

    if level == 0 and '}' in line:
        print(f"OverlayView closes at line {i+1}")

