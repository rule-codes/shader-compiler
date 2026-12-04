internal import Shader

extension Shader.Compiler {
    /// A function, and the buffers it reads from memory that only holds constants.
    struct Key: Hashable {
        var index: Int
        var constants: Set<Int32> = []
    }
}

extension Shader.Compiler.Key {
    /// The function's name in the text.
    var name: String { constants.sorted().reduce(into: "shader_\(index)") { $0 += "_\($1)" } }
}

extension Shader.Compiler.Key: Comparable {
    static func < (first: Self, second: Self) -> Bool { first.name < second.name }
}
