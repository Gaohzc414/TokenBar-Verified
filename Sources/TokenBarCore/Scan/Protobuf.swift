import Foundation

/// 极小的 protobuf 读取器：只拆字段头，子消息按需解析。
/// 不需要的字段（包括对话正文）保持原始字节，不会被解码成字符串。
struct ProtoMessage {
    private enum Value {
        case varint(UInt64)
        case bytes(ArraySlice<UInt8>)
        case fixed
    }

    private let fields: [(number: Int, value: Value)]

    init?(_ data: Data) { self.init(ArraySlice([UInt8](data))) }

    /// 数据不完整或不是 protobuf 时返回 nil。
    private init?(_ bytes: ArraySlice<UInt8>) {
        var fields: [(Int, Value)] = []
        var index = bytes.startIndex

        func varint() -> UInt64? {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while index < bytes.endIndex, shift < 64 {
                let byte = bytes[index]
                index += 1
                result |= UInt64(byte & 0x7F) << shift
                if byte < 0x80 { return result }
                shift += 7
            }
            return nil
        }

        while index < bytes.endIndex {
            guard let key = varint(), key >> 3 > 0, key >> 3 < 1 << 29 else { return nil }
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = varint() else { return nil }
                fields.append((number, .varint(value)))
            case 2:
                guard let length = varint(), length <= UInt64(bytes.endIndex - index) else { return nil }
                fields.append((number, .bytes(bytes[index..<index + Int(length)])))
                index += Int(length)
            case 1, 5:
                let width = key & 7 == 1 ? 8 : 4
                guard bytes.endIndex - index >= width else { return nil }
                index += width
                fields.append((number, .fixed))
            default:
                return nil
            }
        }
        self.fields = fields
    }

    /// 同一字段重复出现时取最后一个（protobuf 语义）。超出合理范围的数值视为无效。
    func count(_ number: Int) -> Int? {
        for field in fields.reversed() where field.number == number {
            if case .varint(let value) = field.value, value < 1 << 40 { return Int(value) }
        }
        return nil
    }

    func string(_ number: Int) -> String? {
        for field in fields.reversed() where field.number == number {
            if case .bytes(let value) = field.value, !value.isEmpty, value.count <= 200 {
                return String(bytes: value, encoding: .utf8)
            }
        }
        return nil
    }

    func message(_ number: Int) -> ProtoMessage? { messages(number).last }

    func messages(_ number: Int) -> [ProtoMessage] {
        fields.compactMap { field in
            guard field.number == number, case .bytes(let value) = field.value else { return nil }
            return ProtoMessage(value)
        }
    }
}
