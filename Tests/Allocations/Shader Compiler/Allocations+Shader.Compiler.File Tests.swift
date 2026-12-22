#if (os(macOS) || os(Linux)) && !DEBUG
    import Benchmark
    import Shader
    import Shader_Compiler
    import Testing

    extension Allocations {
        @Test
        func `Shader Compiler File contents of one text`() {
            let file = Shader.Compiler.File(target: "Picture Renderer", constant: "Picture.Renderer.kernels")
            let text = "kernel void fill(device float *out [[buffer(0)]]) {\n    out[0] = 1;\n}\n"
            Self.record("Shader.Compiler.File.contents(_: String)", expected: 1) {
                Benchmark.consume(file.contents(text))
            }
        }

        @Test
        func `Shader Compiler File contents of named texts`() {
            let file = Shader.Compiler.File(language: .wgsl, target: "Picture Renderer", constant: "Picture.Renderer.kernels", condition: "canImport(Metal)")
            let texts = ["fill": "fn fill() {\n}\n", "blend": "fn blend() {\n}\n"]
            Self.record("Shader.Compiler.File.contents(_: [String: String])", expected: 1) {
                Benchmark.consume(file.contents(texts))
            }
        }
    }
#endif
