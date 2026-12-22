public import Shader

extension Shader.Compiler {
    @frozen public enum Language: String, Hashable, CaseIterable {
        case metal = "Metal"

        case wgsl = "WGSL"
    }
}

extension Shader.Compiler.Language {
    var name: String {
        switch self {
        case .metal: "Metal's shading language"

        case .wgsl: "WGSL, each kernel a module of its own by its name"
        }
    }
}
