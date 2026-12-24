import Foundation

/// iPhoneのプレビュー（クイックルック）は「セルの中の画像」を空白で表示する。
/// そのため同じ見本を普通の画像としても入れ、プレビューだけがそれを表示するように図面XMLを包み直す。
/// Excel は mc:Choice（空）を選び、プレビューは mc:Fallback の画像を選ぶ（実機で確認済み）。
enum XlsxPreview {
    /// 目印：この説明が付いた画像だけをプレビュー専用にする
    static let marker = "pattern-preview"

    static func wrap(_ xml: String) -> String {
        let open = "<xdr:twoCellAnchor", close = "</xdr:twoCellAnchor>"
        let parts = xml.components(separatedBy: open)
        var out = parts[0]
        for part in parts.dropFirst() {
            if part.contains("descr=\"\(marker)\""), let end = part.range(of: close) {
                out += "<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\">"
                out += "<mc:Choice xmlns:a14=\"http://schemas.microsoft.com/office/drawing/2010/main\" Requires=\"a14\"/><mc:Fallback>"
                out += open + String(part[..<end.upperBound])
                out += "</mc:Fallback></mc:AlternateContent>" + String(part[end.upperBound...])
            } else {
                out += open + part
            }
        }
        return out
    }

    /// xlsx（zip）の中の図面XMLだけを書き換える。ほかの中身はそのまま写す。
    static func apply(to data: Data) throws -> Data {
        let b = [UInt8](data)
        let failure = CocoaError(.fileWriteUnknown)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255)] }
        func le32(_ v: Int) -> [UInt8] { le16(v & 0xFFFF) + le16(v >> 16 & 0xFFFF) }

        guard b.count >= 22 else { throw failure }
        var end = b.count - 22
        while end >= 0, u32(end) != 0x06054b50 { end -= 1 }
        guard end >= 0 else { throw failure }
        let count = u16(end + 10)
        var at = u32(end + 16)
        var out: [UInt8] = []
        out.reserveCapacity(b.count + 65_536)
        var directory: [UInt8] = []

        for _ in 0..<count {
            guard at + 46 <= b.count, u32(at) == 0x02014b50 else { throw failure }
            var method = u16(at + 10), crc = u32(at + 16), size = u32(at + 24)
            let packed = u32(at + 20), local = u32(at + 42)
            let nameLength = u16(at + 28)
            guard at + 46 + nameLength <= b.count, local + 30 <= b.count, u32(local) == 0x04034b50 else { throw failure }
            let name = Array(b[(at + 46)..<(at + 46 + nameLength)])
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= b.count else { throw failure }
            var body = Array(b[start..<(start + packed)])
            let path = String(decoding: name, as: UTF8.self)
            if path.hasPrefix("xl/drawings/drawing"), path.hasSuffix(".xml") {
                var plain = Data(body)
                if method != 0 { plain = try (plain as NSData).decompressed(using: .zlib) as Data }
                body = Array(wrap(String(decoding: plain, as: UTF8.self)).utf8)
                method = 0
                size = body.count
                crc = Int(checksum(body))
            }
            let flags = u16(at + 8) & ~8
            // 展開に必要な版・フラグ・圧縮方式・日時・CRC・大きさ・名前の長さ・拡張なし
            var common: [UInt8] = []
            for v in [20, flags, method] { common += le16(v) }
            common += b[(at + 12)..<(at + 16)]
            for v in [crc, body.count, size] { common += le32(v) }
            common += le16(nameLength)
            common += le16(0)
            directory += le32(0x02014b50)
            directory += b[(at + 4)..<(at + 6)]
            directory += common
            directory += le32(0)
            directory += b[(at + 36)..<(at + 42)]
            directory += le32(out.count)
            directory += name
            out += le32(0x04034b50)
            out += common
            out += name
            out += body
            at += 46 + nameLength + u16(at + 30) + u16(at + 32)
        }
        let offset = out.count
        out += directory
        out += le32(0x06054b50)
        for v in [0, 0, count, count] { out += le16(v) }
        out += le32(directory.count)
        out += le32(offset)
        out += le16(0)
        return Data(out)
    }

    private static func checksum(_ bytes: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            c ^= UInt32(byte)
            for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
        }
        return ~c
    }
}
