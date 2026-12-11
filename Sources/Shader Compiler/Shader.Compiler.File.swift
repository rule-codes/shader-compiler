public import Shader

extension Shader.Compiler {
    @frozen public struct File: Sendable, Hashable {
        public var language: Shader.Compiler.Language
        public var target: String
        public var constant: String
        public var condition: String?

        public init(language: Shader.Compiler.Language = .metal, target: String, constant: String, condition: String? = nil) {
            self.language = language
            self.target = target
            self.constant = constant
            self.condition = condition
        }
    }
}

extension Shader.Compiler.File {
    private static let mark = "// rule shader"

    private static let formatting = "// swift-format-ignore-file"

    public init?(reading contents: String) {
        let line = contents.prefix { $0 != "\n" }
        guard line.hasPrefix(Self.mark) else { return nil }
        var rest = line.dropFirst(Self.mark.count)
        var language = Shader.Compiler.Language.metal
        if rest.hasPrefix(" (") {
            guard let close = rest.firstIndex(of: ")"), let named = Shader.Compiler.Language(rawValue: String(rest[rest.index(rest.startIndex, offsetBy: 2)..<close])) else {
                return nil
            }
            language = named
            rest = rest[rest.index(after: close)...]
        }
        guard rest.hasPrefix(": ") else { return nil }
        let parts = rest.dropFirst(2).split(separator: ",", maxSplits: 2).map { part in
            String(part.drop { $0 == " " })
        }
        guard parts.count >= 2, parts[1].contains(".") else { return nil }
        self.init(language: language, target: parts[0], constant: parts[1], condition: parts.count == 3 ? parts[2] : nil)
    }

    public func contents(_ text: String) -> String {
        contents(type: nil) { indent in
            ["\(indent)    package static let \(name) = #\"\"\""] + Self.lines(text, "\(indent)        ") + ["\(indent)        \"\"\"#"]
        }
    }

    public func contents(_ texts: [String: String]) -> String {
        contents(type: "[Swift.String: Swift.String]") { indent in
            var lines = ["\(indent)    package static let \(name): [Swift.String: Swift.String] = ["]
            for (kernel, text) in texts.sorted(by: { $0.key < $1.key }) {
                lines += ["\(indent)        \"\(kernel)\": #\"\"\""] + Self.lines(text, "\(indent)            ") + ["\(indent)            \"\"\"#,"]
            }
            return lines + ["\(indent)    ]"]
        }
    }

    private var name: String { constant.lastIndex(of: ".").map { String(constant[constant.index(after: $0)...]) } ?? constant }

    private static func lines(_ text: String, _ indent: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? "" : "\(indent)\($0)" }
    }

    private func contents(type: String?, _ body: (String) -> [String]) -> String {
        let path = constant.split(separator: ".")
        let holder = path.dropLast().joined(separator: ".")
        let indent = condition == nil ? "" : "    "
        let module = path.first.map(String.init) ?? constant
        let label = language == .metal ? "" : " (\(language.rawValue))"
        var said = Self.mark + label + ": " + target + ", " + constant
        if let condition { said += ", " + condition }
        var lines = [said]
        lines.append(Self.formatting)
        if let condition { lines.append("#if \(condition)") }
        lines += ["\(indent)import \(module)", "", "\(indent)extension \(holder) {"]
        lines += ["\(indent)    /// The kernels of \(target) in \(language.name)."]
        lines += body(indent)
        lines.append("\(indent)}")
        if condition != nil { lines.append("#endif") }
        return lines.joined(separator: "\n") + "\n"
    }
}
