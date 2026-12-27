internal import Shader

extension Shader.Compiler {
    struct Memory {
        var top: Int32
        var size: UInt32
        var image: Image
    }
}

extension Shader.Compiler.Memory {
    static let deepest = Int32.max - 15

    var bottom: Int32 { top &- Int32(bitPattern: size) }
}
