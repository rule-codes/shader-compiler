internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler.WGSL.Body {
    /// A block being written: whether it is a loop, its number, and the name its result is kept in.
    struct Frame {
        var loop: Bool
        var id: UInt32
        var result: (value: W3C.WebAssembly.Value, name: String)?
        /// Whether a branch from a block inside names this one.
        var named = false
    }
}
