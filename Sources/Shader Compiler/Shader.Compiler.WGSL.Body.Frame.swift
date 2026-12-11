internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler.WGSL.Body {
    struct Frame {
        var loop: Bool
        var id: UInt32
        var result: (value: W3C.WebAssembly.Value, name: String)?
        var named = false
    }
}
