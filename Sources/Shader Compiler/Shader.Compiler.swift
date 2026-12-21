public import Apple_Metal_Shading_Language
public import Shader
public import W3C_WGSL
public import W3C_WebAssembly

extension Shader {
    @frozen public enum Compiler {}
}

extension Shader.Compiler {
    public static func metal(_ module: W3C.WebAssembly.Module) throws(Error) -> Apple.MetalShadingLanguage.Source {
        var unit = Unit(module: module, entries: try Entry.entries(of: module))
        return try unit.source()
    }

    public static func wgsl(_ module: W3C.WebAssembly.Module) throws(Error) -> [String: W3C.WGSL.Source] {
        var unit = Unit(module: module, entries: try Entry.entries(of: module))
        return try unit.wgsl()
    }
}
