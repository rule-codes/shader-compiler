internal import Shader

extension Shader.Compiler {
    /// What stands for a module's memory: a stack that ends at `top`, and the image.
    struct Memory {
        var top: Int32
        var size: Int
        var image: Image
    }
}

extension Shader.Compiler.Memory {
    var bottom: Int32 { top - Int32(size) }
}
