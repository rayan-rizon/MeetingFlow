import Foundation

let path = "Sources/MeetingFlow/UI/Main/OverlayView.swift"
let content = try! String(contentsOfFile: path, encoding: .utf8)
var lines = content.components(separatedBy: .newlines)

var stack = [Int]()
for (i, line) in lines.enumerated() {
    // Strip strings and comments
    var clean = line
    clean = clean.replacingOccurrences(of: "\"[^\"]*\"", with: "\"\"", options: .regularExpression)
    clean = clean.components(separatedBy: "//").first ?? ""
    
    for char in clean {
        if char == "{" { stack.append(i+1) }
        else if char == "}" { 
            if !stack.isEmpty { stack.removeLast() }
        }
    }
}
print("Unclosed braces opened at lines: \(stack)")
