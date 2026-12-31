#if Package
    public import Shader_Compiler

    extension Shader.Compiler.Package {
        public enum Step: Sendable, Hashable {
            case compile(target: Swift.String)
            case list(folder: Swift.String)
            case link(target: Swift.String)
        }
    }

    extension Shader.Compiler.Package.Step: CustomStringConvertible {
        public var description: Swift.String {
            switch self {
            case .compile(let target): "compile \(target)"
            case .list(let folder): "list \(folder)"
            case .link(let target): "link \(target)"
            }
        }
    }
#endif
