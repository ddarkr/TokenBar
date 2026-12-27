// From the repository root: swift scripts/render_icon.swift
// Requires Xcode 27 with Icon Composer, ImageMagick and librsvg.
import Foundation

func run(_ command: String, _ arguments: String...) throws {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    task.arguments = [command] + arguments
    try task.run()
    task.waitUntilExit()
    if task.terminationStatus != 0 { exit(task.terminationStatus) }
}

let files = FileManager.default
let work = files.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
try files.createDirectory(atPath: work, withIntermediateDirectories: false)
defer { try? files.removeItem(atPath: work) }

let developer = ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? "/Applications/Xcode.app/Contents/Developer"
let ictool = "\(developer)/../Applications/Icon Composer.app/Contents/Executables/ictool"
for (appearance, name) in [("Dark", "icon"), ("Default", "icon-light")] {
    let set = "\(work)/\(name).iconset"
    try files.createDirectory(atPath: set, withIntermediateDirectories: false)
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let pixels = String(size * scale)
            let suffix = scale == 2 ? "@2x" : ""
            let output = "\(set)/icon_\(size)x\(size)\(suffix).png"
            try run(ictool, "assets/TokenBar.icon", "--export-image", "--output-file", output,
                    "--platform", "macOS", "--rendition", appearance, "--design-generation", "27",
                    "--width", pixels, "--height", pixels, "--scale", "1")
        }
    }
    try run("iconutil", "-c", "icns", set, "-o", "assets/\(name).icns")
}
try run("magick", "\(work)/icon.iconset/icon_256x256.png", "\(work)/icon-light.iconset/icon_256x256.png",
        "+append", "assets/icon-preview.png")

// Export just the mark's group, excluding the app icon's transparent margins.
let svg = try String(contentsOfFile: "assets/brandmark.svg", encoding: .utf8)
let mask = svg.replacingOccurrences(of: "<g fill=\"#10182B\"", with: "<g id=\"mark\" fill=\"black\"")
try mask.write(toFile: "\(work)/mask.svg", atomically: false, encoding: .utf8)
try run("rsvg-convert", "--export-id", "mark", "--format", "pdf", "--output",
        "Sources/TokenBar/Resources/brandmark.pdf", "\(work)/mask.svg")
