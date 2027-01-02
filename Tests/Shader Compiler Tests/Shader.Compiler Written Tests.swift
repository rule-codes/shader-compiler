import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    @Suite
    struct Written {
        static let near = W3C.WebAssembly.Instruction.Address(offset: 0, alignment: 2)

        @Test
        func `A conversion that stops at the ends of its range is the language's own conversion, which does too`() throws {
            let rows: [(saturating: W3C.WebAssembly.Instruction.Saturating, plain: W3C.WebAssembly.Instruction.Numeric, metal: String)] = [
                (.i32TruncSatF32S, .i32TruncF32S, "int t1 = int(l2);"), (.i32TruncSatF32U, .i32TruncF32U, "int t1 = int(uint(l2));"),
                (.i64TruncSatF32S, .i64TruncF32S, "long t1 = long(l2);"), (.i64TruncSatF32U, .i64TruncF32U, "long t1 = long(ulong(l2));"),
            ]
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel(locals: [.f32], [.localGet(2), .saturating(row.saturating), .drop])
                let plain = `Shader.Compiler Tests`.kernel(locals: [.f32], [.localGet(2), .numeric(row.plain), .drop])
                #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").hasSuffix("    " + row.metal))
                #expect(try Shader.Compiler.metal(module) == Shader.Compiler.metal(plain))
                #expect(try Shader.Compiler.wgsl(module) == Shader.Compiler.wgsl(plain))
            }
        }

        @Test
        func `A 32-bit constant is widened before the text`() throws {
            for (numeric, high) in [(.i64ExtendI32S, "4294967295u"), (.i64ExtendI32U, "0u")] as [(W3C.WebAssembly.Instruction.Numeric, String)] {
                let module = `Shader.Compiler Tests`.kernel(locals: [.i64], [.i32(-2), .numeric(numeric), .localSet(2)])
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    l2 = vec2<u32>(4294967294u, \(high));"))
            }
        }

        @Test
        func `A function that gives nothing is called for what it does`() throws {
            var module = `Shader.Compiler Tests`.kernel([.localGet(0), .localGet(1), .call(1)])
            module.functions.append(.init(type: Ordinal(UInt(0)), locals: [], body: []))
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").hasSuffix("    shader_1(s, int(0u), int(0u));"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    shader_1(0i, 0i);"))
        }

        @Test
        func `Without a frame or data every load is zero and a store does nothing`() throws {
            let module = `Shader.Compiler Tests`.kernel([.localGet(0), .localGet(0), .load(.i32Load, Self.near), .store(.i32Store, Self.near)])
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_load").hasSuffix("{\n    return 0u;"))
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_store").hasSuffix("uint value) {"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_load").hasSuffix("{\n    return 0u;"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_store").hasSuffix("value: u32) {"))
        }

        @Test
        func `An address in the frame that waits on the stack while a block runs stays an address in the frame`() throws {
            var module = `Shader.Compiler Tests`.kernel(
                locals: [.i32],
                [
                    .globalGet(0), .i32(16), .numeric(.i32Sub), .localTee(2), .globalSet(0), .localGet(2), .localGet(0), .block(.empty, []), .load(.i32Load, Self.near), .drop,
                    .load(.i32Load, Self.near), .drop,
                ]
            )
            module.globals = [.init(kind: .init(value: .i32, mutable: true), initial: [.i32(1024)])]
            let metal = try `Shader.Compiler Tests`.metal(module, "shader_0")
            #expect(metal.contains("int t3 = l2;\n    int t4 = l0;") && metal.contains("shader_load(s, uint(t4))") && metal.contains("shader_load_stack(s, uint(t3))"))
            let wgsl = try `Shader.Compiler Tests`.wgsl(module, "shader_0")
            #expect(wgsl.contains("let t3 = l2;\n    let t4 = l0;") && wgsl.contains("shader_load(bitcast<u32>(t4))") && wgsl.contains("shader_load_stack(bitcast<u32>(t3))"))
        }

        @Test
        func `A 64-bit word at a known place of a buffer that is only read so is read from constants`() throws {
            let load = [(module: "shader", name: "load_wide", signature: W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i64]))]
            let module = `Shader.Compiler Tests`.kernel(importing: load, [.i32(1), .i32(16), .call(0), .drop])
            let text = try Shader.Compiler.metal(module).text
            #expect(text.contains("long t1 = long(as_type<ulong>(((constant uint2 *)s.c1)[2u]));"), "\(text)")
            #expect(text.contains("s.c1 = b1;"))
        }

        @Test
        func `Entries of one name stand in the order kernel, function, and by name before that`() throws {
            var module = `Shader.Compiler Tests`.kernel([])
            module.exports = ["function_b", "function_a", "kernel_b"].map { .init(name: $0, kind: .function, index: Ordinal(UInt(0))) }
            let lines = try Shader.Compiler.metal(module).text.split(separator: "\n").map(String.init)
            #expect(
                lines.filter { $0.contains(" a(") || $0.contains(" b(") } == [
                    "static inline void a(int p0, int p1) {", "kernel void b(uint2 id [[thread_position_in_grid]]) {", "static inline void b(int p0, int p1) {",
                ]
            )
        }

        @Test
        func `The first line of a file says its target after a colon`() {
            #expect(Shader.Compiler.File(reading: "// rule shader Picture Shader, Picture.kernels\n") == nil)
            #expect(Shader.Compiler.File(reading: "// rule shader (WGSL: Picture Shader, Picture.kernels\n") == nil)
            #expect(Shader.Compiler.File(reading: "// rule shader (WGSL), Picture Shader, Picture.kernels\n") == nil)
            #expect(Shader.Compiler.File(reading: "// rule shader: Picture Shader, Picture.kernels, A, B\n")?.condition == "A, B")
        }

        @Test
        func `The texts of a file stand in the order of their names, whatever order they came in`() {
            let names = (10..<40).map { "k\($0)" }
            let file = Shader.Compiler.File(language: .wgsl, target: "Picture Shader", constant: "Picture.kernels")
            let contents = file.contents([String: String](uniqueKeysWithValues: names.map { ($0, "text of \($0)") }))
            #expect(contents.split(separator: "\n").filter { $0.hasSuffix("\": #\"\"\"") } == names.map { "        \"\($0)\": #\"\"\"" })
        }

        @Test
        func `A constant without a dot is its own name`() {
            let contents = Shader.Compiler.File(target: "Picture Shader", constant: "kernels").contents("a\n")
            #expect(contents.contains("    package static let kernels = #\"\"\"\n"))
        }

        @Test
        func `A file is written whole, with its condition around it and its language in its words`() {
            let metal = Shader.Compiler.File(target: "Picture Shader", constant: "Picture.Renderer.kernels", condition: "canImport(Metal)")
            #expect(
                metal.contents("a\n\n  b") == ##"""
                    // rule shader: Picture Shader, Picture.Renderer.kernels, canImport(Metal)
                    // swift-format-ignore-file
                    #if canImport(Metal)
                        import Picture

                        extension Picture.Renderer {
                            /// The kernels of Picture Shader in Metal's shading language.
                            package static let kernels = #"""
                                a

                                  b
                                """#
                        }
                    #endif

                    """##
            )
            let wgsl = Shader.Compiler.File(language: .wgsl, target: "Picture Shader", constant: "Picture.kernels")
            #expect(
                wgsl.contents(["b": "two\n", "a": "one"]) == ##"""
                    // rule shader (WGSL): Picture Shader, Picture.kernels
                    // swift-format-ignore-file
                    import Picture

                    extension Picture {
                        /// The kernels of Picture Shader in WGSL, each kernel a module of its own by its name.
                        package static let kernels: [Swift.String: Swift.String] = [
                            "a": #"""
                                one
                                """#,
                            "b": #"""
                                two

                                """#,
                        ]
                    }

                    """##
            )
        }

        static func both(_ module: Module, _ metal: String, _ wgsl: String, _ place: SourceLocation = #_sourceLocation) throws {
            let first = try `Shader.Compiler Tests`.metal(module, "shader_0")
            #expect(first.hasSuffix(metal), "\(first)", sourceLocation: place)
            let second = try `Shader.Compiler Tests`.wgsl(module, "shader_0")
            #expect(second.hasSuffix(wgsl), "\(second)", sourceLocation: place)
        }

        @Test
        func `A local that a block may change is no longer the constant it was, however deep the change stands`() throws {
            let change: [Instruction] = [.i32(6), .localSet(2)]
            let blocks: [Instruction] = [
                .block(.empty, [.localGet(0), .brIf(0)] + change), .loop(.empty, change), .block(.empty, [.block(.empty, [.localGet(0), .brIf(1)] + change)]),
                .block(.empty, [.localGet(0), .if(.empty, then: change, else: [])]), .block(.empty, [.localGet(0), .if(.empty, then: [], else: change)]),
                .block(.empty, [.localGet(0), .brIf(0), .i32(6), .localTee(2), .drop]),
            ]
            for block in blocks {
                try Self.both(`Shader.Compiler Tests`.kernel(locals: [.i32], [.i32(5), .localSet(2), block, .localGet(2), .localSet(1)]), "    l1 = l2;", "    l1 = l2;")
            }
            let kept = `Shader.Compiler Tests`.kernel(locals: [.i32], [.i32(5), .localSet(2), .block(.empty, [.localGet(0), .drop]), .localGet(2), .localSet(1)])
            try Self.both(kept, "    l1 = int(5u);", "    l1 = 5i;")
        }

        @Test
        func `A local that a loop changes is no constant from its start, and in a block it is one until the change`() throws {
            let inside: [Instruction] = [.localGet(2), .localSet(1), .i32(6), .localSet(2)]
            let loop = `Shader.Compiler Tests`.kernel(locals: [.i32], [.i32(5), .localSet(2), .loop(.empty, inside)])
            try Self.both(
                loop,
                "    while (true) {\n        l1 = l2;\n        l2 = int(6u);\n        break;\n    }",
                "    loop {\n        l1 = l2;\n        l2 = 6i;\n        break;\n    }"
            )
            let block = `Shader.Compiler Tests`.kernel(locals: [.i32], [.i32(5), .localSet(2), .block(.empty, inside)])
            try Self.both(
                block,
                "    do {\n        l1 = int(5u);\n        l2 = int(6u);\n    } while (false);",
                "    loop {\n        l1 = 5i;\n        l2 = 6i;\n        break;\n    }"
            )
        }

        static func framed(_ body: [Instruction]) -> Module {
            var module = `Shader.Compiler Tests`.kernel(locals: [.i32], [.globalGet(0), .i32(16), .numeric(.i32Sub), .localTee(2), .globalSet(0)] + body)
            module.globals = [.init(kind: .init(value: .i32, mutable: true), initial: [.i32(1024)])]
            return module
        }

        @Test
        func `A local that a block may change holds no address in the frame after it`() throws {
            let load: [Instruction] = [.localGet(2), .load(.i32Load, Self.near), .localSet(1)]
            try Self.both(Self.framed(load), "    int t3 = int(shader_load_stack(s, uint(l2)));\n    l1 = t3;", "    let t3 = bitcast<i32>(shader_load_stack(bitcast<u32>(l2)));\n    l1 = t3;")
            let changed = Self.framed([.block(.empty, [.localGet(0), .brIf(0), .localGet(0), .localSet(2)])] + load)
            try Self.both(changed, "    int t3 = int(shader_load(s, uint(l2)));\n    l1 = t3;", "    let t3 = bitcast<i32>(shader_load(bitcast<u32>(l2)));\n    l1 = t3;")
        }

        @Test
        func `Nothing is written after a branch that is always taken`() throws {
            let after: [Instruction] = [.i32(9), .localSet(0)]
            try Self.both(
                `Shader.Compiler Tests`.kernel([.localGet(0), .brTable([0], otherwise: 0)] + after),
                "    if (l0 == 0u) {\n        return;\n    }\n    return;",
                "    if (l0 == 0i) {\n        return;\n    }\n    return;"
            )
            for leaves: Instruction in [.br(0), .return, .unreachable] {
                try Self.both(`Shader.Compiler Tests`.kernel([leaves] + after), "    return;", "    return;")
            }
        }

        @Test
        func `A branch to a loop goes on with it, and gives its result only at its end`() throws {
            let module = `Shader.Compiler Tests`.kernel([.loop(.result(.i32), [.localGet(0), .brIf(0), .i32(3)]), .localSet(1)])
            try Self.both(
                module,
                """
                    int t1 = int(0u);
                    while (true) {
                        if (l0 != 0u) {
                            continue;
                        }
                        t1 = int(3u);
                        break;
                    }
                    l1 = t1;
                """,
                """
                    var t1: i32 = 0i;
                    loop {
                        if (l0 != 0i) {
                            continue;
                        }
                        t1 = 3i;
                        break;
                    }
                    l1 = t1;
                """
            )
        }

        @Test
        func `Only the first global is the top of the stack, and any other starts at its own value`() throws {
            var module = Self.framed([])
            module.globals.append(.init(kind: .init(value: .i32, mutable: false), initial: [.i32(7)]))
            #expect(try `Shader.Compiler Tests`.metal(module, "k").contains("    s.g0 = int(1024u);\n    s.g1 = int(7u);\n"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "k").contains("    shader_g0 = 1024i;\n    shader_g1 = 7i;\n"))
        }

        @Test
        func `A stack whose top the module does not say starts at the highest address there is`() throws {
            var module = Self.framed([])
            module.globals[0].initial = []
            #expect(try `Shader.Compiler Tests`.metal(module, "k").contains("    s.g0 = int(0u);\n"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "k").contains("    shader_g0 = 0i;\n"))
        }

        @Test
        func `A buffer read at places known and not is one that may be written, for each of its reads`() throws {
            let signature = W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i64])
            let known: [Instruction] = [.i32(1), .i32(16), .call(0), .drop]
            let module = `Shader.Compiler Tests`.kernel(importing: [("shader", "load_wide", signature)], known + [.i32(1), .localGet(0), .call(0), .drop])
            let text = try `Shader.Compiler Tests`.metal(module, "shader_1")
            #expect(text.contains("    long t1 = long(as_type<ulong>(((device const uint2 *)s.r1)[2u]));"), "\(text)")
        }

        @Test
        func `Functions are written lowest first, and those of one height by name`() throws {
            var module = `Shader.Compiler Tests`.kernel((1...12).reversed().flatMap { [Instruction.localGet(0), .localGet(1), .call($0)] })
            for _ in 1...12 { module.functions.append(.init(type: Ordinal(UInt(0)), locals: [], body: [])) }
            let names = [1, 10, 11, 12, 2, 3, 4, 5, 6, 7, 8, 9, 0].map { "shader_\($0)(" }
            let metal = try Shader.Compiler.metal(module).text.split(separator: "\n").filter { $0.contains("void shader_") }
            #expect(metal.count == 13 && zip(metal, names).allSatisfy { $0.contains($1) })
            let wgsl = try Shader.Compiler.wgsl(module)["k"]?.text.split(separator: "\n").filter { $0.contains("fn shader_") } ?? []
            #expect(wgsl.count == 13 && zip(wgsl, names).allSatisfy { $0.contains($1) })
        }

        @Test
        func `Filling and copying bring the functions they call, and no others are needed`() throws {
            let near = Self.framed([.localGet(2), .i32(0), .i32(8), .memoryFill(0)])
            #expect(try Shader.Compiler.wgsl(near)["k"]?.text.contains("fn shader_store_stack(at: u32, value: u32) {") == true)
            let any = `Shader.Compiler Tests`.kernel([.localGet(0), .i32(0), .localGet(1), .memoryFill(0)])
            #expect(try Shader.Compiler.wgsl(any)["k"]?.text.contains("fn shader_store_byte(at: u32, value: u32) {") == true)
            #expect(try Shader.Compiler.metal(any).text.contains("static inline void shader_store_byte("))
        }

        @Test
        func `A function that takes a buffer's number and gives a value has its base for a parameter in WGSL`() throws {
            let load = W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32])
            var module = `Shader.Compiler Tests`.kernel(importing: [("shader", "load", load)], [.i32(5), .localGet(0), .call(2), .drop])
            module.functions.append(.init(type: Ordinal(UInt(1)), locals: [], body: [.localGet(0), .localGet(1), .call(0)]))
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_2") == """
                    fn shader_2(l0: u32, p1: i32) -> i32 {
                        var l1: i32 = p1;
                        let t1 = bitcast<i32>(heap[l0 + (bitcast<u32>(l1) >> 2u)]);
                        return t1;
                    """
            )
        }

        @Test
        func `From the start of a loop a local is what any turn may make of it, however deep the change stands`() throws {
            let change: [Instruction] = [.localGet(0), .localSet(2)]
            for inner: Instruction in [.block(.empty, change), .loop(.empty, change), .if(.empty, then: change, else: []), .if(.empty, then: [], else: change)] {
                let turn: [Instruction] = [.localGet(2), .load(.i32Load, Self.near), .localSet(1), .localGet(0), .localGet(0), inner, .drop, .localGet(1), .brIf(0)]
                let body: [Instruction] = if case .if = inner { turn.filter { $0 != .drop } } else { turn }
                let module = Self.framed([.loop(.empty, body)])
                #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").contains("while (true) {\n        int t3 = int(shader_load(s, uint(l2)));"))
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").contains("loop {\n        let t3 = bitcast<i32>(shader_load(bitcast<u32>(l2)));"))
            }
        }

        @Test
        func `A local that one arm of a condition changes holds no address in the frame after it`() throws {
            let module = Self.framed([.localGet(0), .if(.empty, then: [.localGet(0), .localSet(2)], else: []), .localGet(2), .load(.i32Load, Self.near), .localSet(1)])
            try Self.both(module, "    int t3 = int(shader_load(s, uint(l2)));\n    l1 = t3;", "    let t3 = bitcast<i32>(shader_load(bitcast<u32>(l2)));\n    l1 = t3;")
        }

        @Test
        func `A function called deep inside another brings the buffers it reads and writes`() throws {
            let load = W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32])
            let store = W3C.WebAssembly.Signature(parameters: [.i32, .i32, .i32], results: [])
            func module(_ inner: [Instruction]) -> Module {
                var module = `Shader.Compiler Tests`.kernel(
                    importing: [("shader", "load", load), ("shader", "store", store)],
                    [.localGet(0), .if(.empty, then: [.localGet(0), .localGet(1), .call(3)], else: [])]
                )
                module.functions.append(.init(type: Ordinal(UInt(0)), locals: [], body: inner))
                return module
            }
            let read = try Shader.Compiler.metal(module([.i32(1), .i32(0), .call(0), .drop])).text
            #expect(read.contains("kernel void k(constant uint * b1 [[buffer(1)]], uint2 id"))
            let written = try Shader.Compiler.metal(module([.i32(1), .i32(0), .i32(1), .i32(0), .call(0), .call(1)])).text
            #expect(written.contains("kernel void k(device uint * b1 [[buffer(1)]], uint2 id"))
        }

        @Test
        func `A 64-bit constant is written as a number, and shifts by its lowest six bits`() throws {
            let shifted = `Shader.Compiler Tests`.kernel(locals: [.i64], [.localGet(2), .i64(69), .numeric(.i64Shl), .localSet(2)])
            #expect(try `Shader.Compiler Tests`.metal(shifted, "shader_0").contains("long t1 = long(ulong(l2) << 5u);"))
            let added = `Shader.Compiler Tests`.kernel(locals: [.i64], [.localGet(2), .i64(-1), .numeric(.i64Add), .localSet(2)])
            #expect(try `Shader.Compiler Tests`.metal(added, "shader_0").contains("long t1 = long(ulong(l2) + 18446744073709551615ul);"))
        }

        @Test
        func `A constant that is no number in WGSL is made from its bits`() throws {
            for bits: UInt32 in [0x7F80_0000, 0xFF80_0000, 0x7FC0_0000] {
                let text = try Shader.Compiler.wgsl(`Shader.Compiler Tests`.kernel(locals: [.f32], [.f32(bits), .localSet(2)]))["k"]?.text ?? ""
                #expect(`Shader.Compiler Tests`.function("shader_0", in: text).hasSuffix("    l2 = shader_f32(\(bits)u);"), "\(text)")
                #expect(text.contains("fn shader_f32(bits: u32) -> f32 {"), "\(text)")
            }
        }

        @Test
        func `A sum over the lanes of one lane is its own value in WGSL`() throws {
            let one = W3C.WebAssembly.Signature(parameters: [.f32], results: [.f32])
            for name in ["prefix", "final"] {
                let module = `Shader.Compiler Tests`.kernel(importing: [("shader", name, one)], locals: [.f32, .f32], [.localGet(2), .call(0), .localSet(3)])
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_1").hasSuffix("    l3 = l2;"))
            }
        }
    }
}
