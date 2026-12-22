import Foundation

public enum PairingKey {
    public static func parse(_ text: String) -> Data? {
        var bytes = Array(text.utf8)
        if bytes.last == 10 { bytes.removeLast() }
        guard bytes.count == 64, bytes.allSatisfy(isHex) else { return nil }

        var key = Data(capacity: 32)
        for index in stride(from: 0, to: bytes.count, by: 2) {
            guard let high = hexValue(bytes[index]), let low = hexValue(bytes[index + 1]) else {
                return nil
            }
            key.append((high << 4) | low)
        }
        return key
    }

    public static func parse(_ data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return parse(text)
    }

    public static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) ||
            (byte >= 65 && byte <= 70) ||
            (byte >= 97 && byte <= 102)
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 55
        case 97...102: byte - 87
        default: nil
        }
    }
}
