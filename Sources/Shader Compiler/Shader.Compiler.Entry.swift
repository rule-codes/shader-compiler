internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler {
    struct Entry {
        var kind: Kind
        var name: String
        var exported: String
        var index: Int
    }
}

extension Shader.Compiler.Entry {
    static func entries(of module: W3C.WebAssembly.Module) throws(Shader.Compiler.Error) -> [Self] {
        var entries: [Self] = []
        entries.reserveCapacity(module.exports.count)
        for export in module.exports where export.kind == .function {
            let kinds = [("kernel_", Kind.kernel), ("function_", Kind.function), ("vertex_", Kind.vertex), ("fragment_", Kind.fragment)]
            for (prefix, kind) in kinds where export.name.hasPrefix(prefix) {
                let entry = Self(kind: kind, name: String(export.name.dropFirst(prefix.count)), exported: export.name, index: export.index)
                let wanted: W3C.WebAssembly.Signature? =
                    switch kind {
                    case .kernel, .vertex: .init(parameters: [.i32, .i32], results: [])
                    case .fragment: .init(parameters: [.f32, .f32], results: [])
                    case .function: nil
                    }
                if let wanted, module.signature(at: entry.index) != wanted {
                    throw .signature(entry: export.name)
                }
                entries.append(entry)
            }
        }
        guard !entries.isEmpty else { throw .entries }
        return entries.sorted { ($0.name, $0.kind.order) < ($1.name, $1.kind.order) }
    }
}

extension Shader.Compiler.Entry {
    var draws: Bool { kind == .vertex || kind == .fragment }
}
