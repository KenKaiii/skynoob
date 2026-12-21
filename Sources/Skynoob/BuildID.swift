import Foundation
import MachO

/// Which build is running, for the run log: the version, when the program was built and the start of its binary's UUID.
enum BuildID {
    static let text: String = {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let built = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return [version, built.map { Date.ISO8601FormatStyle(timeZone: .current).format($0) }, uuid.map { String($0.prefix(8)) }]
            .compactMap { $0 }.joined(separator: " ")
    }()
    private static var uuid: String? {
        guard let header = _dyld_get_image_header(0) else { return nil }
        var cursor = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0..<header.pointee.ncmds {
            let command = cursor.assumingMemoryBound(to: load_command.self).pointee
            if command.cmd == UInt32(LC_UUID) { return UUID(uuid: cursor.assumingMemoryBound(to: uuid_command.self).pointee.uuid).uuidString }
            cursor = cursor.advanced(by: Int(command.cmdsize))
        }
        return nil
    }
}
