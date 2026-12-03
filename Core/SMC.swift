import Foundation
import IOKit

/// AppleSMC'ye doğrudan erişim. Okumak için yetki gerekmez, yazmak için kök gerekir.
final class SMC {
    enum Failure: Error, CustomStringConvertible {
        case notFound(String)
        case io(String, kern_return_t)
        case smc(String, UInt8)
        case badSize(String)

        var description: String {
            switch self {
            case .notFound(let key): return "\(key) yok"
            case .io(let key, let code): return "\(key): IOKit 0x\(String(UInt32(bitPattern: code), radix: 16))"
            case .smc(let key, let code): return "\(key): SMC 0x\(String(code, radix: 16))"
            case .badSize(let key): return "\(key): beklenmeyen boyut"
            }
        }
    }

    // SMCKeyData yapısının (80 bayt) kullanılan alanları.
    private static let structSize = 80
    private static let sizeOffset = 28, resultOffset = 40, commandOffset = 42, bytesOffset = 48
    private static let readCommand: UInt8 = 5, writeCommand: UInt8 = 6, infoCommand: UInt8 = 9

    private var connection: io_connect_t = 0
    private var sizes: [String: Int] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit { IOServiceClose(connection) }

    private func call(_ key: String, command: UInt8, size: Int = 0, bytes: [UInt8] = []) throws -> [UInt8] {
        var input = [UInt8](repeating: 0, count: Self.structSize)
        var output = input
        let code = key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        withUnsafeBytes(of: code) { input.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: UInt32(size)) {
            input.replaceSubrange(Self.sizeOffset..<Self.sizeOffset + 4, with: $0)
        }
        input[Self.commandOffset] = command
        input.replaceSubrange(Self.bytesOffset..<Self.bytesOffset + bytes.count, with: bytes)
        var outputSize = Self.structSize
        let status = IOConnectCallStructMethod(connection, 2, input, Self.structSize, &output, &outputSize)
        guard status == kIOReturnSuccess else { throw Failure.io(key, status) }
        let result = output[Self.resultOffset]
        if result == 0x84 { throw Failure.notFound(key) }
        guard result == 0 else { throw Failure.smc(key, result) }
        return output
    }

    private func size(of key: String) throws -> Int {
        if let known = sizes[key] { return known }
        let info = try call(key, command: Self.infoCommand)
        let size = info[Self.sizeOffset..<Self.sizeOffset + 4].reversed().reduce(0) { $0 << 8 | Int($1) }
        guard (1...32).contains(size) else { throw Failure.badSize(key) }
        sizes[key] = size
        return size
    }

    func read(_ key: String) throws -> [UInt8] {
        let size = try size(of: key)
        let output = try call(key, command: Self.readCommand, size: size)
        return Array(output[Self.bytesOffset..<Self.bytesOffset + size])
    }

    func write(_ key: String, _ bytes: [UInt8]) throws {
        guard try size(of: key) == bytes.count else { throw Failure.badSize(key) }
        _ = try call(key, command: Self.writeCommand, size: bytes.count, bytes: bytes)
    }

    func readFloat(_ key: String) throws -> Double {
        let bytes = try read(key)
        guard bytes.count == 4 else { throw Failure.badSize(key) }
        return Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
    }

    func writeFloat(_ key: String, _ value: Double) throws {
        try write(key, withUnsafeBytes(of: Float(value)) { Array($0) })
    }
}

// MARK: - Fan ve sıcaklık

struct FanReading: Equatable, Sendable {
    var rpm: Int
    var minimum: Int
    var maximum: Int
    var manual: Bool
}

struct TemperatureReading: Equatable, Sendable {
    var average: Int
    var hottest: Int
}

extension SMC {
    /// M2 ailesinde işlemci çekirdeklerinin sıcaklığı. Macs Fan Control'ün "çekirdek ortalaması" ile aynı iş.
    private static let coreKeys = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j", "Te05"]

    func fans() throws -> [FanReading] {
        let count = Int(try read("FNum").first ?? 0)
        return try (0..<count).map { index in
            FanReading(rpm: Int(try readFloat("F\(index)Ac").rounded()),
                       minimum: Int(try readFloat("F\(index)Mn").rounded()),
                       maximum: Int(try readFloat("F\(index)Mx").rounded()),
                       manual: try read("F\(index)Md").first == 1)
        }
    }

    func temperature() -> TemperatureReading? {
        // Uykudaki çekirdek anlamsız küçük değer verir; onlar sayılmaz.
        let values = Self.coreKeys.compactMap { try? readFloat($0) }.filter { $0 > 10 && $0 < 130 }
        guard let hottest = values.max() else { return nil }
        return TemperatureReading(average: Int((values.reduce(0, +) / Double(values.count)).rounded()),
                                  hottest: Int(hottest.rounded()))
    }
}
