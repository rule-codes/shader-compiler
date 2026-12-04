internal import Apple_Metal_Shading_Language
internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler.Body {
    /// A value on the stack, and what stands for it in the text.
    struct Entry {
        var value: W3C.WebAssembly.Value
        var expression: Apple.MSL.Expression
    }
}
