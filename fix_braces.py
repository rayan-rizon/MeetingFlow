lines = open("/tmp/OverlayView.orig.swift").read().split('\n')
for i, l in enumerate(lines):
    if l.strip() == "}":
        if 'padding(.trailing' in lines[i-1] or 'padding(.trailing' in lines[i-2]:
            print(f"Brace at line {i+1}")
            
