import SwiftUI
import AppKit

/// The Mac user's full name and account picture (read once, no permissions needed).
enum UserProfile {
    static let name: String = {
        let n = NSFullUserName()
        return n.isEmpty ? NSUserName() : n
    }()

    /// The Mac's name as System Settings shows it ("Sebastian's MacBook Pro").
    static var macName: String { Host.current().localizedName ?? ProcessInfo.processInfo.hostName }

    static let picture: NSImage? = {
        // The account photo lives in the local directory service as hex-encoded JPEG.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/dscl")
        p.arguments = [".", "-read", "/Users/\(NSUserName())", "JPEGPhoto"]
        let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
        if (try? p.run()) != nil {
            let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            p.waitUntilExit()
            let hex = text.replacingOccurrences(of: "JPEGPhoto:", with: "").filter { $0.isHexDigit }
            var data = Data(capacity: hex.count / 2)
            var i = hex.startIndex
            while let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex), i < hex.endIndex {
                if let b = UInt8(hex[i..<j], radix: 16) { data.append(b) }
                i = j
            }
            if let img = NSImage(data: data) { return img }
        }
        return nil
    }()

    static var initials: String {
        name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}
