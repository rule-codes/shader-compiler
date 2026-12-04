public import Shader

extension Shader.Compiler {
    /// A GPU's language a file carries kernels in.
    public enum Language: String, Sendable, Hashable, CaseIterable {
        case metal = "Metal"

        case wgsl = "WGSL"
    }
}

extension Shader.Compiler.Language {
    /// What a file's documentation calls it.
    var name: String {
        switch self {
        case .metal: "Metal's shading language"

        case .wgsl: "WGSL, each kernel a module of its own by its name"
        }
    }
}
