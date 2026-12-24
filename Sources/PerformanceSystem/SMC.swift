import Foundation
import IOKit

/// The controller in every Mac that measures power, temperatures and fans. Reading it needs no special rights.
///
/// Apple doesn't document it. Each call sends and receives the same 80 bytes, laid out as in `Field`.
final class SMC {
    struct Key {
        var code: UInt32
        var size: UInt32
        var type: UInt32
    }

    private enum Field {
        static let key = 0, size = 28, type = 32, result = 40, command = 42, index = 44, value = 48, end = 80
    }

    private enum Command {
        static let read: UInt8 = 5, nameAtIndex: UInt8 = 8, describe: UInt8 = 9
    }

    private let connection: io_connect_t

    /// Nil where there is none, as in a virtual Mac.
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
    }

    deinit { IOServiceClose(connection) }

    /// Every key's name. Takes over 10 ms, so call it once.
    func names() -> [String] {
        // The count is the one number stored with its high byte first.
        guard let key = key("#KEY"), let bytes = call(Command.read, key: key.code, size: key.size) else { return [] }
        let count = Self.load(bytes, Field.value).byteSwapped
        guard count < 100_000 else { return [] }
        return (0..<count).compactMap { index in
            call(Command.nameAtIndex, index: index).map { Self.name(Self.load($0, Field.key)) }
        }
    }

    func key(_ name: String) -> Key? {
        let code = Self.code(name)
        guard let bytes = call(Command.describe, key: code) else { return nil }
        return Key(code: code, size: Self.load(bytes, Field.size), type: Self.load(bytes, Field.type))
    }

    func read(_ key: Key) -> Double? {
        guard let bytes = call(Command.read, key: key.code, size: key.size) else { return nil }
        return Self.number(type: key.type, bits: Self.load(bytes, Field.value))
    }

    private func call(_ command: UInt8, key: UInt32 = 0, size: UInt32 = 0, index: UInt32 = 0) -> Reply? {
        var input = Reply()
        withUnsafeMutableBytes(of: &input) {
            $0.storeBytes(of: key, toByteOffset: Field.key, as: UInt32.self)
            $0.storeBytes(of: size, toByteOffset: Field.size, as: UInt32.self)
            $0.storeBytes(of: command, toByteOffset: Field.command, as: UInt8.self)
            $0.storeBytes(of: index, toByteOffset: Field.index, as: UInt32.self)
        }
        var output = Reply()
        var length = Field.end
        guard IOConnectCallStructMethod(connection, 2, &input, Field.end, &output, &length) == KERN_SUCCESS else { return nil }
        // Anything but 0 means the key is missing or can't be read.
        let result = withUnsafeBytes(of: output) { $0[Field.result] }
        return result == 0 ? output : nil
    }

    /// 80 bytes that need no memory allocation.
    private typealias Words = (UInt64, UInt64, UInt64, UInt64, UInt64)
    private struct Reply {
        var first: Words = (0, 0, 0, 0, 0)
        var second: Words = (0, 0, 0, 0, 0)
    }

    private static func load(_ reply: Reply, _ offset: Int) -> UInt32 {
        withUnsafeBytes(of: reply) { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    // MARK: - Decoding

    /// Names and types are four characters packed into a number.
    static func code(_ name: String) -> UInt32 { name.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }, as: UTF8.self)
    }

    /// Only the types that Apple silicon uses for the values read here.
    static func number(type: UInt32, bits: UInt32) -> Double? {
        switch name(type) {
        case "flt ":
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case "ui8 ": return Double(bits & 0xFF)
        default: return nil
        }
    }
}
