internal import Shader

extension Shader.Compiler {
    /// What is done with the memory a parameter numbers.
    struct Access: Hashable {
        var written = false
    }
}
