import Foundation

let path = "Sources/MeetingFlow/UI/Main/OverlayView.swift"
let content = try! String(contentsOfFile: path, encoding: .utf8)
var lines = content.components(separatedBy: .newlines)

// We want to delete the extra brace at line 607 which breaks the Body View.
// Let's just remove line 607.
lines.remove(at: 606)

let newContent = lines.joined(separator: "\n")
try! newContent.write(toFile: path, atomically: true, encoding: .utf8)
