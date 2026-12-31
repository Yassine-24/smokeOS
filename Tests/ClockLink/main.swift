// Mac participant in the mock peripheral test. Stop after a grant so the
// Windows client has to recover with a read-only lookup.
import Foundation
var cipher = ClockCipher(Data(repeating: 1, count: 32))
func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
func send(_ data: Data) -> String { hex(cipher.seal(data)!) }
func step(_ line: String) -> String {
    if line == "pulse" { return send(Data("P1".utf8)) }
    if line == "hello" { return hex(cipher.hello) }
    let packet = Data(stride(from: 0, to: line.count, by: 2).map { UInt8(line.dropFirst($0).prefix(2), radix: 16)! })
    if cipher.challenge(packet) { return send(Data("P1".utf8)) }
    guard let record = cipher.open(packet) else { return "ignored" }
    precondition(cipher.open(packet) == nil)
    if record.first == 90 { return "standby" }
    if record.first == 81 {
        let id = record[1..<17]
        let root = String(decoding: record.dropFirst(17), as: UTF8.self)
        let reply = Data("F".utf8) + id + ClockCipher.number(0) + Data("Neptune.".utf8)
        return "lookup " + String(decoding: id, as: UTF8.self) + " " + root + " " + send(reply)
    }
    if record.first == 89 { return "active" }
    if record.first == 71 { return "grant " + String(decoding: record.dropFirst(), as: UTF8.self) }
    if record.first == 100 {
        let offset = ClockCipher.value(record[17..<21]) + record.count - 25
        let id = record[1..<17]
        let ack = send(Data("A".utf8) + id + ClockCipher.number(offset))
        return offset == ClockCipher.value(record[21..<25]) ? ack + " " + send(Data("S".utf8) + id) : ack
    }
    return ""
}
while let line = readLine() { print(step(line)); fflush(stdout) }
