#if Package
    public import Git
    public import Shader_Compiler

    extension Shader.Compiler.Package {
        public struct Source {
            public let path: Git.Path
            public let contents: Swift.String
            public let file: Shader.Compiler.File
        }
    }
#endif
