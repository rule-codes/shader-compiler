import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    @Suite
    struct Control {
        static func metal(_ body: [Instruction]) throws -> String { try `Shader.Compiler Tests`.metal(`Shader.Compiler Tests`.kernel(body), "shader_0") }

        static func wgsl(_ body: [Instruction]) throws -> String { try `Shader.Compiler Tests`.wgsl(`Shader.Compiler Tests`.kernel(body), "shader_0") }

        @Test
        func `Both arms of a condition give its result, and a branch leaves it`() throws {
            let body: [Instruction] = [
                .localGet(0), .if(.result(.i32), then: [.localGet(1)], else: [.localGet(0), .i32(1), .numeric(.i32Add)]), .localSet(1),
                .localGet(0), .if(.empty, then: [.i32(5), .localSet(0), .br(0)], else: []),
            ]
            #expect(
                try Self.metal(body) == """
                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        int t1 = int(0u);
                        do {
                            if (l0 != 0u) {
                                t1 = l1;
                            } else {
                                int t2 = int(uint(l0) + 1u);
                                t1 = t2;
                            }
                        } while (false);
                        l1 = t1;
                        do {
                            if (l0 != 0u) {
                                l0 = int(5u);
                                break;
                            }
                        } while (false);
                    """
            )
            #expect(
                try Self.wgsl(body) == """
                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var t1: i32 = 0i;
                        loop {
                            if (l0 != 0i) {
                                t1 = l1;
                            } else {
                                let t2 = bitcast<i32>(bitcast<u32>(l0) + 1u);
                                t1 = t2;
                            }
                            break;
                        }
                        l1 = t1;
                        loop {
                            if (l0 != 0i) {
                                l0 = 5i;
                                break;
                            }
                            break;
                        }
                    """
            )
        }

        @Test
        func `A table branches by number, and any number beyond it leaves the function`() throws {
            let body: [Instruction] = [.block(.empty, [.block(.empty, [.localGet(0), .brTable([0, 1], otherwise: 2)]), .i32(7), .localSet(1)]), .return]
            #expect(
                try Self.metal(body) == """
                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        uint target = 0u;
                        do {
                            do {
                                if (l0 == 0u) {
                                    break;
                                }
                                if (l0 == 1u) {
                                    target = 1u;
                                    break;
                                }
                                return;
                            } while (false);
                            if (target != 0u) {
                                break;
                            }
                            l1 = int(7u);
                        } while (false);
                        if (target == 1u) {
                            target = 0u;
                        }
                        return;
                    """
            )
            #expect(
                try Self.wgsl(body) == """
                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var shader_target: u32 = 0u;
                        loop {
                            loop {
                                if (l0 == 0i) {
                                    break;
                                }
                                if (l0 == 1i) {
                                    shader_target = 1u;
                                    break;
                                }
                                return;
                                break;
                            }
                            if (shader_target != 0u) {
                                break;
                            }
                            l1 = 7i;
                            break;
                        }
                        if (shader_target == 1u) {
                            shader_target = 0u;
                        }
                        return;
                    """
            )
        }

        @Test
        func `A branch from inside a block to the loop around it goes on with the loop`() throws {
            let inner: [Instruction] = [.localGet(0), .brIf(1), .localGet(1), .brIf(2)]
            let body: [Instruction] = [.block(.empty, [.loop(.empty, [.block(.empty, inner), .localGet(0), .i32(1), .numeric(.i32Sub), .localSet(0)])])]
            #expect(
                try Self.metal(body) == """
                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        uint target = 0u;
                        do {
                            while (true) {
                                do {
                                    if (l0 != 0u) {
                                        target = 2u;
                                        break;
                                    }
                                    if (l1 != 0u) {
                                        target = 1u;
                                        break;
                                    }
                                } while (false);
                                if (target != 0u) {
                                    if (target == 2u) {
                                        target = 0u;
                                        continue;
                                    }
                                    break;
                                }
                                int t1 = int(uint(l0) - 1u);
                                l0 = t1;
                                break;
                            }
                            if (target != 0u) {
                                break;
                            }
                        } while (false);
                        if (target == 1u) {
                            target = 0u;
                        }
                    """
            )
            #expect(
                try Self.wgsl(body) == """
                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var shader_target: u32 = 0u;
                        loop {
                            loop {
                                loop {
                                    if (l0 != 0i) {
                                        shader_target = 2u;
                                        break;
                                    }
                                    if (l1 != 0i) {
                                        shader_target = 1u;
                                        break;
                                    }
                                    break;
                                }
                                if (shader_target != 0u) {
                                    if (shader_target == 2u) {
                                        shader_target = 0u;
                                        continue;
                                    }
                                    break;
                                }
                                let t1 = bitcast<i32>(bitcast<u32>(l0) - 1u);
                                l0 = t1;
                                break;
                            }
                            if (shader_target != 0u) {
                                break;
                            }
                            break;
                        }
                        if (shader_target == 1u) {
                            shader_target = 0u;
                        }
                    """
            )
        }

        @Test
        func `A local read before it changes keeps its old value, and one set to a constant is that constant`() throws {
            let body: [Instruction] = [
                .localGet(0), .localGet(1), .localGet(1), .localSet(0), .drop, .i32(4), .localTee(1), .numeric(.i32Add), .drop, .localGet(0), .localGet(1), .localGet(0), .select, .drop, .localGet(0),
                .block(.empty, [.i32(9), .localSet(0)]), .drop, .unreachable,
            ]
            #expect(
                try Self.metal(body) == """
                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        int t1 = l0;
                        l0 = l1;
                        l1 = int(4u);
                        int t2 = int(uint(t1) + 4u);
                        int t3 = (l0 != 0u) ? l0 : int(4u);
                        int t4 = l0;
                        do {
                            l0 = int(9u);
                        } while (false);
                        return;
                    """
            )
            #expect(
                try Self.wgsl(body) == """
                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        let t1 = l0;
                        l0 = l1;
                        l1 = 4i;
                        let t2 = bitcast<i32>(bitcast<u32>(t1) + 4u);
                        let t3 = select(4i, l0, l0 != 0i);
                        let t4 = l0;
                        loop {
                            l0 = 9i;
                            break;
                        }
                        return;
                    """
            )
        }

        @Test(arguments: [
            (W3C.WebAssembly.Value.i32, "int", "int(0u)", "i32", "0i"), (.i64, "long", "long(0ul)", "vec2<u32>", "vec2<u32>(0u, 0u)"), (.f32, "float", "as_type<float>(0u)", "f32", "0.0f"),
        ])
        func `A function that ends before its result gives zero, and one that branches out gives what it branched with`(
            value: W3C.WebAssembly.Value,
            metal: String,
            metalZero: String,
            wgsl: String,
            wgslZero: String
        ) throws {
            var module = `Shader.Compiler Tests`.kernel(locals: [value], [.localGet(2), .call(2), .drop, .localGet(2), .call(1), .drop])
            module.types.append(.init(parameters: [value], results: [value]))
            module.functions += [
                .init(type: Ordinal(UInt(1)), locals: [], body: [.block(.result(value), [.localGet(0), .br(1)]), .return]), .init(type: Ordinal(UInt(1)), locals: [], body: [.unreachable]),
            ]
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_1").hasSuffix(" l0) {\n    \(metal) t1 = \(metalZero);\n    do {\n        return l0;\n    } while (false);\n    return t1;"))
            #expect(try `Shader.Compiler Tests`.metal(module, "shader_2").hasSuffix("\(metal) l0) {\n    return \(metalZero);"))
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_1")
                    == "fn shader_1(p0: \(wgsl)) -> \(wgsl) {\n    var l0: \(wgsl) = p0;\n    var t1: \(wgsl) = \(wgslZero);\n    loop {\n        return l0;\n        break;\n    }\n    return t1;"
            )
            #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_2") == "fn shader_2(p0: \(wgsl)) -> \(wgsl) {\n    var l0: \(wgsl) = p0;\n    return \(wgslZero);")
        }

        @Test
        func `A branch out of a function without the result it promises is refused`() throws {
            var module = `Shader.Compiler Tests`.kernel([.call(1), .drop])
            module.types.append(.init(parameters: [], results: [.i32]))
            module.functions.append(.init(type: Ordinal(UInt(1)), locals: [], body: [.br(0)]))
            #expect(throws: Shader.Compiler.Error.malformed(function: 1)) { try Shader.Compiler.metal(module) }
            #expect(throws: Shader.Compiler.Error.malformed(function: 1)) { try Shader.Compiler.wgsl(module) }
        }

        @Test
        func `A function for Metal gives nothing, one value, or the results it set as a vector`() throws {
            let signature = W3C.WebAssembly.Signature(parameters: [.i32, .f32], results: [])
            let results = [W3C.WebAssembly.Import(module: "shader", name: "result", kind: .function(0))]
            let pair = `Shader.Compiler Tests`.module("function_pair", signature, [.i32(0), .localGet(1), .call(0), .i32(1), .f32(0), .call(0)], imports: results)
            #expect(
                try Shader.Compiler.metal(pair).text == """
                    struct Shader_State {
                        float result0;
                        float result1;
                    };

                    static __attribute__((always_inline)) void shader_1(thread Shader_State & s, int l0, float l1) {
                        s.result0 = l1;
                        s.result1 = as_type<float>(0u);
                    }

                    static inline float2 pair(int p0, float p1) {
                        Shader_State s;
                        shader_1(s, p0, p1);
                        return float2(s.result0, s.result1);
                    }

                    """
            )
            #expect(throws: Shader.Compiler.Error.signature(entry: "pair")) { try Shader.Compiler.wgsl(pair) }
            let nothing = `Shader.Compiler Tests`.module("function_nothing", signature, [], imports: [])
            #expect(try `Shader.Compiler Tests`.metal(nothing, "nothing") == "static inline void nothing(int p0, float p1) {\n    Shader_State s;\n    shader_0(s, p0, p1);")
        }
    }
}
