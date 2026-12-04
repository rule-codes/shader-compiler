internal import Shader
internal import W3C_WGSL
internal import W3C_WebAssembly

extension Shader.Compiler.WGSL.Body {
    /// A value on the stack, and what stands for it in the text.
    struct Entry {
        var value: W3C.WebAssembly.Value
        var expression: W3C.WGSL.Expression
    }
}
