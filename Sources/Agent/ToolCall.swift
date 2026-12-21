import Foundation

package struct ToolCall: Sendable, Equatable {
    enum Name: String, Sendable { case input, copyRegion = "copy_region", display, zoom, full, inspect, watch, file, skills, skill, servers, tools, schema, call, result, invalid }
    let name: Name
    let data: Data
    let bounds: CGRect
    let frame: CGSize
    func point(_ pair: Any?) throws -> CGPoint {
        guard let p = pair as? [NSNumber], p.count == 2, p.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue.isFinite }) else { throw Issue("Expected [x,y]") }
        return Shot(jpeg: Data(), width: Int(frame.width), height: Int(frame.height), bounds: bounds).point(p[0].doubleValue, p[1].doubleValue)
    }
    var arguments: [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }
    init(_ raw: String?, _ arguments: Any?, shot: Shot) {
        bounds = shot.bounds
        frame = CGSize(width: shot.width, height: shot.height)
        if let raw, let name = Name(rawValue: raw), let dictionary = arguments as? [String: Any],
           let encoded = try? JSONSerialization.data(withJSONObject: dictionary, options: .sortedKeys), encoded.count <= 1_048_576 {
            self.name = name
            data = encoded
        } else { name = .invalid; data = Data() }
    }
    static func parse(_ text: String, shot: Shot) -> ToolCall {
        let parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        let args = parts.count == 2 ? try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) : nil
        return ToolCall(parts.first.map(String.init), args, shot: shot)
    }
}

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) throws -> String {
        guard let value = self[key] as? String else { throw Issue("Expected string: " + key) }
        return value
    }
    func integer(_ key: String, default fallback: Int? = nil) throws -> Int {
        if self[key] == nil, let fallback { return fallback }
        guard let value = self[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(), let result = Int(value.stringValue) else { throw Issue("Expected integer: " + key) }
        return result
    }
}
