#if Package
    public import Git
    public import Shader_Compiler

    extension Shader.Compiler.Package {
        public struct Generated {
            public let path: Git.Path
            public let current: Swift.String
            public let wanted: Swift.String
        }
    }

    extension Shader.Compiler.Package.Generated {
        public var fresh: Swift.Bool { current == wanted }
    }
#endif
