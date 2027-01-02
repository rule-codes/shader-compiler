import Testing

@testable import Shader_Compiler

extension `Shader.Compiler Tests` {
    @Suite
    struct Malformed {
        static let near = W3C.WebAssembly.Instruction.Address(offset: 0, alignment: 2)

        static func body(_ module: Module, _ function: Int) throws(Shader.Compiler.Error) {
            var body = Shader.Compiler.WGSL.Body(module: module, key: .init(index: function), numbering: [:], unread: [:], surveyed: [:])
            body.entry = true
            _ = try body.function()
        }

        static func refused(_ module: Module, _ error: Shader.Compiler.Error, in function: Int = 0, _ place: SourceLocation = #_sourceLocation) {
            #expect(throws: error, sourceLocation: place) { try Shader.Compiler.metal(module) }
            #expect(throws: error, sourceLocation: place) { try Shader.Compiler.wgsl(module) }
            #expect(throws: error, sourceLocation: place) { try Self.body(module, function) }
        }

        static func refused(_ body: [Instruction], _ place: SourceLocation = #_sourceLocation) {
            refused(`Shader.Compiler Tests`.kernel(body), .malformed(function: 0), in: 0, place)
        }

        static func framed(_ size: Int32, top: Int32 = 1024, _ body: [Instruction] = [], calls: Int32? = nil) -> Module {
            func frame(_ size: Int32) -> [Instruction] { [.globalGet(0), .i32(size), .numeric(.i32Sub), .globalSet(0)] }
            var module = `Shader.Compiler Tests`.kernel(frame(size) + body)
            module.globals = [.init(kind: .init(value: .i32, mutable: true), initial: [.i32(top)])]
            if let calls {
                module.functions.append(.init(type: Ordinal(UInt(0)), locals: [], body: frame(calls)))
                module.functions[0].body += [.localGet(0), .localGet(1), .call(1)]
            }
            return module
        }

        @Test
        func `A block takes only what it gave itself, never what stood on the stack before it`() {
            Self.refused([.i32(1), .block(.empty, [.drop])])
            Self.refused([.i32(1), .loop(.empty, [.drop])])
            Self.refused([.i32(1), .i32(1), .if(.empty, then: [.drop], else: [])])
            Self.refused([.i32(1), .i32(1), .if(.empty, then: [], else: [.drop])])
            Self.refused([.i32(1), .if(.empty, then: [.i32(1), .br(0)], else: [.drop])])
            Self.refused([.i32(1), .block(.result(.i32), [.br(0)]), .drop, .drop])
        }

        @Test
        func `A block that ends in a branch may leave more on the stack than it gives, and what stood before it stays`() throws {
            let body: [Instruction] = [.localGet(0), .block(.result(.i32), [.i32(5), .i32(7), .br(0)]), .numeric(.i32Add), .drop]
            #expect(
                try `Shader.Compiler Tests`.metal(`Shader.Compiler Tests`.kernel(body), "shader_0").contains(
                    "t2 = int(7u);\n        break;\n    } while (false);\n    int t3 = int(uint(t1) + uint(t2));"
                )
            )
            #expect(
                try `Shader.Compiler Tests`.wgsl(`Shader.Compiler Tests`.kernel(body), "shader_0").contains(
                    "t2 = 7i;\n        break;\n        break;\n    }\n    let t3 = bitcast<i32>(bitcast<u32>(t1) + bitcast<u32>(t2));"
                )
            )
        }

        @Test
        func `A branch goes to a block around it or out of the function, and nowhere else`() throws {
            #expect(try `Shader.Compiler Tests`.metal(`Shader.Compiler Tests`.kernel([.br(0)]), "shader_0").contains("return;"))
            #expect(try `Shader.Compiler Tests`.wgsl(`Shader.Compiler Tests`.kernel([.br(0)]), "shader_0").contains("return;"))
            for label in [1, -1, .max, .min] { Self.refused([.br(label)]) }
        }

        @Test
        func `A call names a function of the module, and a number below zero is none`() {
            for callee in [1, -1, .max, .min] {
                let module = `Shader.Compiler Tests`.kernel([.call(callee)])
                #expect(throws: Shader.Compiler.Error.malformed(function: callee)) { try Shader.Compiler.metal(module) }
                #expect(throws: Shader.Compiler.Error.malformed(function: callee)) { try Shader.Compiler.wgsl(module) }
            }
        }

        @Test
        func `An export names a function of the module, and a number below zero is none`() {
            for index in [1, -1, .max, .min] {
                for name in ["kernel_k", "function_k"] {
                    var module = `Shader.Compiler Tests`.kernel([])
                    module.exports[0].name = name
                    module.exports[0].index = index
                    let error: Shader.Compiler.Error = name == "kernel_k" ? .signature(entry: name) : .malformed(function: index)
                    #expect(throws: error) { try Shader.Compiler.metal(module) }
                    #expect(throws: error) { try Shader.Compiler.wgsl(module) }
                }
            }
        }

        @Test
        func `Beside an imported function too, an export below zero is no function`() {
            var module = `Shader.Compiler Tests`.kernel(importing: [("env", "sinf", .init(parameters: [.f32], results: [.f32]))], [])
            module.exports[0].name = "function_k"
            for index in [0, 2, -1, .min] {
                module.exports[0].index = index
                #expect(throws: Shader.Compiler.Error.malformed(function: index)) { try Shader.Compiler.metal(module) }
                #expect(throws: Shader.Compiler.Error.malformed(function: index)) { try Shader.Compiler.wgsl(module) }
            }
        }

        @Test
        func `A stack that starts at the lowest address goes round to the highest, and the first global is its top again`() throws {
            let module = Self.framed(16, top: 0)
            #expect(try `Shader.Compiler Tests`.metal(module, "k").contains("s.g0 = int(0u);"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "k").contains("shader_g0 = 0i;"))
            let lowest = Self.framed(16, top: .min, [.localGet(0), .i32(1), .store(.i32Store, .init(offset: 0, alignment: 2))])
            #expect(try Shader.Compiler.metal(lowest).text.contains("if ((at - 2147483632u) < 16u) {"))
            #expect(try Shader.Compiler.wgsl(lowest)["k"]?.text.contains("if ((at - 2147483632u) < 16u) {") == true)
        }

        @Test
        func `Frames that together are larger than the address space are refused, and the largest that fit are not`() throws {
            let most = Int32.max - 15
            for module in [Self.framed(most + 1), Self.framed(.max), Self.framed(16, calls: most)] {
                #expect(throws: Shader.Compiler.Error.malformed(function: 0)) { try Shader.Compiler.metal(module) }
                #expect(throws: Shader.Compiler.Error.malformed(function: 0)) { try Shader.Compiler.wgsl(module) }
            }
            for module in [Self.framed(most), Self.framed(16, calls: most - 16)] {
                #expect(try Shader.Compiler.metal(module).text.contains("uint memory[536870908];"))
                #expect(try Shader.Compiler.wgsl(module)["k"]?.text.contains("var<private> shader_memory: array<u32, 536870908>;") == true)
            }
        }

        @Test
        func `Taking a number below zero from the top of the stack makes no frame`() throws {
            let module = Self.framed(-16, [.localGet(0), .load(.i32Load, .init(offset: 0, alignment: 2)), .drop])
            #expect(try !Shader.Compiler.metal(module).text.contains("memory"))
            #expect(try Shader.Compiler.wgsl(module)["k"]?.text.contains("shader_memory") == false)
            for none: Int32 in [-16, 0] {
                let later = Self.framed(none, [.globalGet(0), .i32(32), .numeric(.i32Sub), .globalSet(0)])
                #expect(try Shader.Compiler.metal(later).text.contains("uint memory[8];"))
            }
        }

        @Test
        func `An instruction takes values of its own kinds from the stack, and none that is not there`() {
            Self.refused([.drop])
            Self.refused([.i32(0), .f32(0), .numeric(.i32Add), .drop])
            Self.refused([.i32(1), .i32(1), .select])
            Self.refused([.store(.i32Store, Self.near)])
            var called = `Shader.Compiler Tests`.kernel([.i32(0), .call(1)])
            called.functions.append(.init(type: Ordinal(UInt(0)), locals: [], body: []))
            Self.refused(called, .malformed(function: 0))
            let load = [(module: "shader", name: "load", signature: W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32]))]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: load, [.i32(0), .call(0), .drop]), .malformed(function: 1), in: 1)
            Self.refused([.block(.result(.i32), [.f32(0), .br(0)]), .drop])
            for name in ["prefix", "final"] {
                let sum = [(module: "shader", name: name, signature: W3C.WebAssembly.Signature(parameters: [.f32], results: [.f32]))]
                Self.refused(`Shader.Compiler Tests`.kernel(importing: sum, [.call(0), .drop]), .malformed(function: 1), in: 1)
            }
            let sum = [(module: "shader", name: "prefix", signature: W3C.WebAssembly.Signature(parameters: [.f32], results: []))]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: sum, [.call(0)]), .malformed(function: 1), in: 1)
        }

        @Test
        func `A local or a global is one the function has`() {
            for number in [2, -1] {
                Self.refused([.localGet(number), .drop])
                Self.refused([.i32(0), .localSet(number)])
                Self.refused([.i32(0), .localTee(number), .drop])
                Self.refused([.globalGet(number), .drop])
            }
            Self.refused([.localTee(0)])
        }

        @Test
        func `A block may name a type of the module that takes and gives nothing`() throws {
            var module = `Shader.Compiler Tests`.kernel([.block(.type(1), [.nop])])
            module.types += [.init(parameters: [], results: []), .init(parameters: [], results: [.i32])]
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").hasSuffix("    do {\n    } while (false);"))
            #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    loop {\n        break;\n    }"))
            for type in [0, 2, 3, -1] {
                module.functions[0].body = [.block(.type(type), [])]
                Self.refused(module, .block(function: 0))
            }
        }

        @Test
        func `A function has a type of the module, and gives one value at most`() {
            var module = `Shader.Compiler Tests`.kernel([.i32(0), .i32(0)])
            module.exports[0].name = "function_k"
            module.types.append(.init(parameters: [], results: [.i32, .i32]))
            for type in [1, 2] {
                module.functions[0].type = type
                Self.refused(module, .malformed(function: 0))
            }
        }

        @Test
        func `A double is refused wherever it stands, and so is an instruction with no words in the language`() {
            Self.refused(`Shader.Compiler Tests`.kernel(locals: [.f64], []), .value(.f64, function: 0))
            let doubles: [[Instruction]] = [
                [.f64(0), .drop], [.i32(0), .load(.f64Load, Self.near), .drop], [.i32(0), .i32(0), .store(.f64Store, Self.near)], [.numeric(.f64Add)], [.f32(0), .saturating(.i32TruncSatF64S)],
            ]
            for body in doubles { Self.refused(`Shader.Compiler Tests`.kernel(body), .value(.f64, function: 0)) }
            Self.refused(`Shader.Compiler Tests`.kernel([.memorySize(0)]), .instruction("memorySize(0)", function: 0))
        }

        @Test
        func `An instruction on a memory past the first, and a tail call, is refused by its name`() {
            let second = W3C.WebAssembly.Instruction.Address(memory: Ordinal(UInt(1)), offset: 0, alignment: 2)
            let refused: [Instruction] = [
                .load(.i32Load, second), .store(.i32Store, second), .memoryFill(1), .memoryCopy(to: 1, from: 0), .memoryCopy(to: 0, from: 1),
                .returnCall(0), .returnCallIndirect(type: 0, table: 0),
            ]
            for instruction in refused {
                let body: [Instruction] = [.i32(0), .i32(0), .i32(0), instruction]
                Self.refused(`Shader.Compiler Tests`.kernel(body), .instruction("\(instruction)", function: 0))
            }
        }

        @Test
        func `The number of a buffer, a place or one of four components is known before the text, and components are four`() {
            let load = W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32])
            let texel = [(module: "shader", name: "texel", signature: W3C.WebAssembly.Signature(parameters: [.i32], results: [.f32]))]
            for component: Instruction in [.i32(4), .i32(-1), .localGet(0)] {
                Self.refused(`Shader.Compiler Tests`.kernel(importing: texel, [component, .call(0), .drop]), .constant(function: 1), in: 1)
            }
            let result = [(module: "shader", name: "result", signature: W3C.WebAssembly.Signature(parameters: [.i32, .f32], results: []))]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: result, [.localGet(0), .f32(0), .call(0)]), .constant(function: 1), in: 1)
            let varying = [(module: "shader", name: "varying_flat", signature: load)]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: varying, [.localGet(0), .i32(0), .call(0), .drop]), .constant(function: 1), in: 1)
            let buffer = [(module: "shader", name: "load", signature: load)]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: buffer, [.localGet(0), .i32(0), .call(0), .drop]), .constant(function: 1), in: 1)
            let unknown = [(module: "env", name: "pow", signature: load)]
            Self.refused(`Shader.Compiler Tests`.kernel(importing: unknown, [.i32(0), .i32(0), .call(0), .drop]), .imported(module: "env", name: "pow"), in: 1)
        }

        @Test
        func `WGSL has 32 buffers and 8 textures`() throws {
            let load = [(module: "shader", name: "load", signature: W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32]))]
            let fetch = [(module: "shader", name: "texture_load", signature: W3C.WebAssembly.Signature(parameters: [.i32, .i32, .i32], results: []))]
            func buffer(_ number: Int32) -> Module { `Shader.Compiler Tests`.kernel(importing: load, [.i32(number), .i32(0), .call(0), .drop]) }
            func texture(_ number: Int32) -> Module { `Shader.Compiler Tests`.kernel(importing: fetch, [.i32(number), .i32(0), .i32(0), .call(0)]) }
            for (number, base) in [(0, "[0u].x"), (6, "[1u].z"), (31, "[7u].w")] as [(Int32, String)] {
                #expect(try `Shader.Compiler Tests`.wgsl(buffer(number), "shader_1_\(number)").contains("heap[dispatch.bases\(base) + 0u]"))
            }
            #expect(try Shader.Compiler.wgsl(texture(7))["k"]?.text.contains("@group(1) @binding(7) var shader_texture7: texture_2d<f32>;") == true)
            for module in [buffer(32), buffer(-1), texture(8), texture(-1)] {
                #expect(throws: Shader.Compiler.Error.constant(function: 1)) { try Shader.Compiler.wgsl(module) }
            }
        }

        @Test
        func `A texture is read or written by one kernel in WGSL, not both`() {
            let module = `Shader.Compiler Tests`.kernel(
                importing: [
                    ("shader", "texture_load", .init(parameters: [.i32, .i32, .i32], results: [])),
                    ("shader", "texture_store", .init(parameters: [.i32, .f32, .f32, .f32, .f32, .i32, .i32], results: [])),
                ],
                [.i32(1), .i32(0), .i32(0), .call(0), .i32(1), .f32(0), .f32(0), .f32(0), .f32(0), .i32(0), .i32(0), .call(1)]
            )
            #expect(throws: Shader.Compiler.Error.constant(function: 2)) { try Shader.Compiler.wgsl(module) }
        }

        @Test
        func `A vertex stage gives its position and a fragment stage its four components, or it is refused by name`() {
            var vertex = `Shader.Compiler Tests`.kernel([])
            vertex.exports[0].name = "vertex_k"
            var fragment = `Shader.Compiler Tests`.kernel(importing: [("shader", "result", .init(parameters: [.i32, .f32], results: []))], [.i32(0), .f32(0), .call(0)])
            fragment.types[0] = .init(parameters: [.f32, .f32], results: [])
            fragment.exports[0].name = "fragment_k"
            for (module, name) in [(vertex, "vertex_k"), (fragment, "fragment_k")] {
                #expect(throws: Shader.Compiler.Error.stage(entry: name)) { try Shader.Compiler.metal(module) }
                #expect(throws: Shader.Compiler.Error.stage(entry: name)) { try Shader.Compiler.wgsl(module) }
            }
        }

        @Test
        func `A function for Metal reads no buffer, and the results it sets start at the first and stand alone`() {
            let load = (module: "shader", name: "load", signature: W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32]))
            let result = (module: "shader", name: "result", signature: W3C.WebAssembly.Signature(parameters: [.i32, .f32], results: []))
            func set(_ numbers: Int32...) -> [Instruction] { numbers.flatMap { [.i32($0), .f32(0), .call(1)] } }
            for body in [[.i32(0), .i32(0), .call(0), .drop], set(0), set(1, 2), set(0, 1, 2, 3, 4)] as [[Instruction]] {
                var module = `Shader.Compiler Tests`.kernel(importing: [load, result], body)
                module.exports[0].name = "function_k"
                #expect(throws: Shader.Compiler.Error.signature(entry: "k")) { try Shader.Compiler.metal(module) }
            }
            var both = `Shader.Compiler Tests`.kernel(importing: [load, result], set(0, 1) + [.i32(0)])
            both.exports[0].name = "function_k"
            both.types[0].results = [.i32]
            #expect(throws: Shader.Compiler.Error.signature(entry: "k")) { try Shader.Compiler.metal(both) }
        }

        @Test
        func `A branch out of a function that gives a value has that value, and an imported function has a type of the module`() {
            var module = `Shader.Compiler Tests`.kernel([.br(0)])
            module.exports[0].name = "function_k"
            module.types[0].results = [.i32]
            Self.refused(module, .malformed(function: 0))
            var imported = `Shader.Compiler Tests`.kernel(importing: [("shader", "barrier", .init(parameters: [], results: []))], [.call(0)])
            imported.imports[0].kind = .function(9)
            Self.refused(imported, .malformed(function: 1), in: 1)
        }
    }
}
