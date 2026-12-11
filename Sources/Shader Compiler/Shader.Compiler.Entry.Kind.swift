internal import Shader

extension Shader.Compiler.Entry {
    enum Kind {
        case kernel

        case function

        case vertex

        case fragment
    }
}

extension Shader.Compiler.Entry.Kind {
    var order: Int {
        switch self {
        case .kernel: 0
        case .function: 1
        case .vertex: 2
        case .fragment: 3
        }
    }
}
