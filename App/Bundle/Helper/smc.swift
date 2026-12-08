// SPDX-License-Identifier: GPL-3.0-only
//
// LeanMac SMC tool: reads and writes the AppleSMC charge-control keys of Apple Silicon Macs, nothing else.
// The privileged helper (`leanmac-power`) runs it as root from /Library/PrivilegedHelperTools/com.local.leanmac.smc.
//
//   smc -k <key> -r          print "  KEY  [type]  (bytes xx ..)", exit 0; a missing key prints an error, exit 1
//   smc -k <key> -w <hex>    write the bytes, exit 0 only when the SMC accepted them
//   smc -k <key> -n <hex>    dry run: exit 0 when a write would pass the allowlist, without opening the SMC (tests)
//
// Every key and value is checked against the allowlists below BEFORE the SMC is opened, so this binary cannot be used
// to change fans, sensors or any other SMC setting, even by root. Built by Scripts/build-smc.sh (arm64 only).
import IOKit

/// Exit codes: 0 success, 1 SMC failure or missing key, 2 usage error or a key/value that is not allowed.
enum Exit {
    static let ok: Int32 = 0
    static let smc: Int32 = 1
    static let usage: Int32 = 2
}

/// Keys the helper reads. `CHLT` is the macOS charge limit, read only.
let readableKeys: Set<String> = ["bfF0", "bfD0", "bfE0", "CHTE", "CH0B", "CH0C", "CHIE", "CHLT"]

/// Values the helper may write, per key. `bfD0`/`bfE0` take a percentage in the first byte.
func isAllowedWrite(key: String, bytes: [UInt8]) -> Bool {
    switch key {
    case "bfF0", "CH0B", "CH0C": return bytes == [0x00] || bytes == [0x02]
    case "CHIE": return bytes == [0x00] || bytes == [0x08]
    case "CHTE": return bytes == [0x00, 0x00, 0x00, 0x00] || bytes == [0x01, 0x00, 0x00, 0x00]
    case "bfD0", "bfE0": return bytes.count == 4 && (1...100).contains(bytes[0]) && bytes[1...] == [0, 0, 0]
    default: return false
    }
}

func fail(_ message: String, _ code: Int32) -> Never {
    // The message never contains the key name: the helper treats "output mentions the key" as "key exists".
    print("Error: \(message)")
    exit(code)
}

func parseHex(_ text: String) -> [UInt8]? {
    let digits = Array(text.utf8)
    guard !digits.isEmpty, digits.count % 2 == 0, digits.count <= 64 else { return nil }
    func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return c - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return c - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return c - UInt8(ascii: "A") + 10
        default: return nil
        }
    }
    var bytes: [UInt8] = []
    var i = 0
    while i < digits.count {
        guard let hi = nibble(digits[i]), let lo = nibble(digits[i + 1]) else { return nil }
        bytes.append(hi << 4 | lo)
        i += 2
    }
    return bytes
}

// MARK: - AppleSMC user client (SMCKeyData_t, 80 bytes)
// Offsets: key 0, keyInfo.dataSize 28, keyInfo.dataType 32, result 40, data8 (command) 42, bytes 48..79.

let structSize = 80
let kernelIndexSMC: UInt32 = 2
let cmdReadBytes: UInt8 = 5
let cmdWriteBytes: UInt8 = 6
let cmdReadKeyInfo: UInt8 = 9

func fourCC(_ s: String) -> UInt32 {
    s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

func u32(_ b: [UInt8], _ offset: Int) -> UInt32 {
    UInt32(b[offset]) | UInt32(b[offset + 1]) << 8 | UInt32(b[offset + 2]) << 16 | UInt32(b[offset + 3]) << 24
}

func put(_ value: UInt32, into b: inout [UInt8], at offset: Int) {
    for i in 0..<4 { b[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(i))) }
}

func openSMC() -> io_connect_t {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
    guard service != 0 else { fail("no SMC found", Exit.smc) }
    defer { IOObjectRelease(service) }
    var conn: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else { fail("cannot open the SMC", Exit.smc) }
    return conn
}

func call(_ conn: io_connect_t, _ input: [UInt8]) -> [UInt8]? {
    var output = [UInt8](repeating: 0, count: structSize)
    var outputSize = structSize
    let result = IOConnectCallStructMethod(conn, kernelIndexSMC, input, structSize, &output, &outputSize)
    return result == KERN_SUCCESS && output[40] == 0 ? output : nil
}

/// (dataSize, dataType) of a key, or nil when this Mac does not have it.
func keyInfo(_ conn: io_connect_t, _ key: UInt32) -> (size: Int, type: UInt32)? {
    var input = [UInt8](repeating: 0, count: structSize)
    put(key, into: &input, at: 0)
    input[42] = cmdReadKeyInfo
    guard let out = call(conn, input) else { return nil }
    return (Int(u32(out, 28)), u32(out, 32))
}

func typeName(_ type: UInt32) -> String {
    let chars = (0..<4).map { UInt8(truncatingIfNeeded: type >> (24 - 8 * UInt32($0))) }
    return String(decoding: chars.map { (32...126).contains($0) ? $0 : UInt8(ascii: "?") }, as: UTF8.self)
}

// MARK: - Main

let args = CommandLine.arguments
let usage = "usage: smc -k <key> -r | smc -k <key> -w <hex> | smc -k <key> -n <hex>"
guard args.count >= 4, args[1] == "-k" else { fail(usage, Exit.usage) }
let key = args[2]
guard key.utf8.count == 4, readableKeys.contains(key) else { fail("key not allowed", Exit.usage) }

var writeBytes: [UInt8]? = nil
switch (args.count, args[3]) {
case (4, "-r"):
    break
case (5, "-w"), (5, "-n"):
    guard let bytes = parseHex(args[4]) else { fail("value must be 1-32 hexadecimal bytes", Exit.usage) }
    guard isAllowedWrite(key: key, bytes: bytes) else { fail("value not allowed for this key", Exit.usage) }
    if args[3] == "-n" { exit(Exit.ok) }
    writeBytes = bytes
default:
    fail(usage, Exit.usage)
}

let conn = openSMC()   // closed by the kernel when the process exits
let code = fourCC(key)
guard let info = keyInfo(conn, code) else { fail("key not found", Exit.smc) }

/// The current value of the key, or nil when the SMC refuses the read.
func readValue(_ conn: io_connect_t, _ key: UInt32, size: Int) -> [UInt8]? {
    guard size > 0, size <= 32 else { return nil }
    var input = [UInt8](repeating: 0, count: structSize)
    put(key, into: &input, at: 0)
    put(UInt32(size), into: &input, at: 28)
    input[42] = cmdReadBytes
    return call(conn, input).map { Array($0[48..<(48 + size)]) }
}

if let bytes = writeBytes {
    guard bytes.count == info.size else { fail("value size does not match the key", Exit.usage) }
    // Like the upstream smc tool: only write a key whose current value can be read.
    guard readValue(conn, code, size: info.size) != nil else { fail("SMC read failed", Exit.smc) }
    var input = [UInt8](repeating: 0, count: structSize)
    put(code, into: &input, at: 0)
    put(UInt32(bytes.count), into: &input, at: 28)
    input[42] = cmdWriteBytes
    input.replaceSubrange(48..<(48 + bytes.count), with: bytes)
    guard call(conn, input) != nil else { fail("SMC write failed", Exit.smc) }
    exit(Exit.ok)
}

let header = "  \(key)  [\(typeName(info.type))]  "
guard info.size > 0, info.size <= 32 else {
    print(header + "no data")
    exit(Exit.smc)
}
guard let value = readValue(conn, code, size: info.size) else { fail("SMC read failed", Exit.smc) }
let hex = value.map { b -> String in
    let digits = Array("0123456789abcdef")
    return String([digits[Int(b >> 4)], digits[Int(b & 0x0f)]])
}
print(header + "(bytes " + hex.joined(separator: " ") + ")")
exit(Exit.ok)
