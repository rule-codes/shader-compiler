internal import Apple_Metal_Shading_Language
internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler.Body {
    /// An integer operation's width and its types.
    struct Width {
        var value: W3C.WebAssembly.Value
        var signed: Apple.MSL.Kind
        var unsigned: Apple.MSL.Kind
        var mask: UInt32
    }
}

extension Shader.Compiler.Body.Width {
    static let narrow = Self(value: .i32, signed: .int, unsigned: .uint, mask: 31)
    static let wide = Self(value: .i64, signed: .long, unsigned: .ulong, mask: 63)
}
