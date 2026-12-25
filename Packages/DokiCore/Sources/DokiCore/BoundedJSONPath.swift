import Foundation

/// The subscription's structural JSON paths only: keys, array indices and wildcards.
/// No script predicates, recursive descent, eval or executable expressions.
enum BoundedJSONPath {
    static func strings(_ object: Any, path: String) throws -> [String] {
        guard path.first == "$", path.count <= 1024 else { throw DirectServiceError("JSON 路径暂不支持。") }
        let characters = Array(path.dropFirst())
        var index = 0, depth = 0, values: [Any] = [object]
        while index < characters.count {
            depth += 1
            guard depth <= 16 else { throw DirectServiceError("JSON 路径过深。") }
            var keys: [String] = [], wildcard = false, arrayIndex: Int?
            if characters[index] == "." {
                index += 1
                let start = index
                while index < characters.count, characters[index].isLetter || characters[index].isNumber || characters[index] == "_" { index += 1 }
                guard start < index else { throw DirectServiceError("JSON 路径字段无效。") }
                keys = [String(characters[start..<index])]
            } else if characters[index] == "[" {
                index += 1; let start = index
                while index < characters.count, characters[index] != "]" { index += 1 }
                guard index < characters.count else { throw DirectServiceError("JSON 路径未闭合。") }
                let body = String(characters[start..<index]).trimmingCharacters(in: .whitespaces)
                index += 1
                if body == "*" { wildcard = true }
                else if let number = Int(body), (0..<2000).contains(number) { arrayIndex = number }
                else {
                    keys = body.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    guard !keys.isEmpty, keys.allSatisfy({ ($0.hasPrefix("'") && $0.hasSuffix("'")) || ($0.hasPrefix("\"") && $0.hasSuffix("\"")) }) else { throw DirectServiceError("该 JSON 路径需要未支持的表达式。") }
                    keys = keys.map { String($0.dropFirst().dropLast()) }
                }
            } else { throw DirectServiceError("该 JSON 路径需要未支持的表达式。") }
            var next: [Any] = []
            for value in values.prefix(2000) {
                if wildcard, let array = value as? [Any] { next.append(contentsOf: array.prefix(max(0, 2000 - next.count))) }
                else if let arrayIndex, let array = value as? [Any], array.indices.contains(arrayIndex) { next.append(array[arrayIndex]) }
                else if let dictionary = value as? [String: Any] { next.append(keys.compactMap({ dictionary[$0] }).first(where: { !($0 is NSNull) }) ?? NSNull()) }
                else { next.append(NSNull()) }
                if next.count >= 2000 { break }
            }
            values = next
        }
        return values.map { value in
            if let string = value as? String { return string }
            if let number = value as? NSNumber { return number.stringValue }
            return ""
        }
    }
}
