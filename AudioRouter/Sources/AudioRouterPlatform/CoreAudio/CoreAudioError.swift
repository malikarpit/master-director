import Foundation
import CoreAudio

/// Decodes a 32-bit integer / OSStatus / OSType into a human-readable four-character code string.
public func fourCC(_ value: UInt32) -> String {
    let bytes: [UInt8] = [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >>  8) & 0xFF),
        UInt8( value        & 0xFF)
    ]
    let s = String(bytes.compactMap {
        ($0 >= 32 && $0 <= 126) ? Character(UnicodeScalar($0)) : nil
    })
    return s.count == 4 ? "'\(s)'" : String(format: "0x%08X", value)
}

/// Formats an OSStatus into both numeric and 4CC representations.
public func formatOSStatus(_ status: OSStatus) -> String {
    "\(status) (\(fourCC(UInt32(bitPattern: status))))"
}
