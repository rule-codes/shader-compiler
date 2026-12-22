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
        contents(type: nil, size: text.utf8.count) { indent, out in
            out += indent
            out += "    package static let "
            out += name
            out += " = #\"\"\"\n"
            Self.append(text, indent, "        ", to: &out)
            out += indent
            out += "        \"\"\"#\n"
        }
    }

    public func contents(_ texts: [String: String]) -> String {
        let size = texts.reduce(0) { $0 + $1.key.utf8.count + $1.value.utf8.count + 64 }
        return contents(type: "[Swift.String: Swift.String]", size: size) { indent, out in
            out += indent
            out += "    package static let "
            out += name
            out += ": [Swift.String: Swift.String] = [\n"
            var previous: String?
            while let (kernel, text) = Self.next(in: texts, after: previous) {
                previous = kernel
                out += indent
                out += "        \""
                out += kernel
                out += "\": #\"\"\"\n"
                Self.append(text, indent, "            ", to: &out)
                out += indent
                out += "            \"\"\"#,\n"
            }
            out += indent
            out += "    ]\n"
        }
    }

    private static func next(in texts: [String: String], after previous: String?) -> (key: String, value: String)? {
        var next: (key: String, value: String)?
        for entry in texts {
            if let previous, entry.key <= previous { continue }
            if let found = next, found.key <= entry.key { continue }
            next = entry
        }
        return next
    }

    private var name: Substring {
        constant.lastIndex(of: ".").map { constant[constant.index(after: $0)...] } ?? constant[...]
    }

    private static func append(_ text: String, _ indent: String, _ inner: String, to out: inout String) {
        var rest = text[...]
        while true {
            let end = rest.firstIndex(of: "\n") ?? rest.endIndex
            let line = rest[..<end]
            if !line.isEmpty {
                out += indent
                out += inner
                out += line
            }
            out += "\n"
            guard end < rest.endIndex else { return }
            rest = rest[rest.index(after: end)...]
        }
    }

    private func contents(type: String?, size: Int, _ body: (String, inout String) -> Void) -> String {
        let indent = condition == nil ? "" : "    "
        let holder = constant.lastIndex(of: ".").map { constant[..<$0] } ?? ""
        let module = constant.firstIndex(of: ".").map { constant[..<$0] } ?? constant[...]
        var out = ""
        out.reserveCapacity(512 + size + 2 * constant.utf8.count + target.utf8.count + (condition?.utf8.count ?? 0))
        out += Self.mark
        if language != .metal {
            out += " ("
            out += language.rawValue
            out += ")"
        }
        out += ": "
        out += target
        out += ", "
        out += constant
        if let condition {
            out += ", "
            out += condition
        }
        out += "\n"
        out += Self.formatting
        out += "\n"
        if let condition {
            out += "#if "
            out += condition
            out += "\n"
        }
        out += indent
        out += "import "
        out += module
        out += "\n\n"
        out += indent
        out += "extension "
        out += holder
        out += " {\n"
        out += indent
        out += "    /// The kernels of "
        out += target
        out += " in "
        out += language.name
        out += ".\n"
        body(indent, &out)
        out += indent
        out += "}\n"
        if condition != nil {
            out += "#endif\n"
        }
        return out
    }
}
