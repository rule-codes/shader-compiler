import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    @Suite
    struct Imported {
        static let one = W3C.WebAssembly.Signature(parameters: [.f32], results: [.f32])
        static let two = W3C.WebAssembly.Signature(parameters: [.f32, .f32], results: [.f32])
        static let load = W3C.WebAssembly.Signature(parameters: [.i32, .i32], results: [.i32])
        static let store = W3C.WebAssembly.Signature(parameters: [.i32, .i32, .i32], results: [])

        static let functions: [(module: String, name: String, metal: String, wgsl: String, constant: String)] = [
            ("shader", "exp", "exp(l2)", "exp(l2)", "exp(shader_keep_f32(0x1.0p0f))"),
            ("shader", "sin", "sin(l2)", "sin(l2)", "sin(shader_keep_f32(0x1.0p0f))"),
            ("shader", "cos", "cos(l2)", "cos(l2)", "cos(shader_keep_f32(0x1.0p0f))"),
            ("shader", "atan2", "atan2(l2, l3)", "atan2(l2, l3)", "atan2(shader_keep_f32(0x1.0p0f), shader_keep_f32(0x1.0p1f))"),
            ("shader", "pow", "pow(l2, l3)", "pow(l2, l3)", "pow(shader_keep_f32(0x1.0p0f), shader_keep_f32(0x1.0p1f))"),
            ("env", "powf", "pow(l2, l3)", "pow(l2, l3)", "pow(shader_keep_f32(0x1.0p0f), shader_keep_f32(0x1.0p1f))"),
            ("env", "atan2f", "atan2(l2, l3)", "atan2(l2, l3)", "atan2(shader_keep_f32(0x1.0p0f), shader_keep_f32(0x1.0p1f))"),
            ("env", "tanf", "tan(l2)", "tan(l2)", "tan(shader_keep_f32(0x1.0p0f))"),
            ("env", "atanf", "atan(l2)", "atan(l2)", "atan(shader_keep_f32(0x1.0p0f))"),
            ("env", "roundf", "round(l2)", "shader_round(l2)", "shader_round(0x1.0p0f)"),
            ("env", "fmodf", "fmod(l2, l3)", "l2 % l3", "shader_keep_f32(0x1.0p0f) % 0x1.0p1f"),
        ]

        @Test
        func `A function of floats is the language's own, and in WGSL its constants are kept from being worked out by the shader's compiler`() throws {
            for row in Self.functions {
                let double = row.metal.contains(",")
                let imports = [(module: row.module, name: row.name, signature: double ? Self.two : Self.one)]
                let module = `Shader.Compiler Tests`.kernel(importing: imports, locals: [.f32, .f32], (double ? [.localGet(2), .localGet(3)] : [.localGet(2)]) + [.call(0), .drop])
                #expect(try `Shader.Compiler Tests`.metal(module, "shader_1").hasSuffix("    float t1 = \(row.metal);"), "\(row.name)")
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_1").hasSuffix("    let t1 = \(row.wgsl);"), "\(row.name)")
                let known = `Shader.Compiler Tests`.kernel(importing: imports, (double ? [.f32(0x3F80_0000), .f32(0x4000_0000)] : [.f32(0x3F80_0000)]) + [.call(0), .drop])
                #expect(try `Shader.Compiler Tests`.wgsl(known, "shader_1").hasSuffix("    let t1 = \(row.constant);"), "\(row.name)")
            }
        }

        @Test
        func `A half is its bits in a 32-bit integer`() throws {
            let wide = `Shader.Compiler Tests`.kernel(importing: [("env", "__extendhfsf2", .init(parameters: [.i32], results: [.f32]))], [.localGet(0), .call(0), .drop])
            #expect(try `Shader.Compiler Tests`.metal(wide, "shader_1").hasSuffix("    float t1 = float(as_type<half>(ushort(l0)));"))
            #expect(try `Shader.Compiler Tests`.wgsl(wide, "shader_1").hasSuffix("    let t1 = unpack2x16float(bitcast<u32>(l0)).x;"))
            let narrow = `Shader.Compiler Tests`.kernel(importing: [("env", "__truncsfhf2", .init(parameters: [.f32], results: [.i32]))], locals: [.f32], [.localGet(2), .call(0), .drop])
            #expect(try `Shader.Compiler Tests`.metal(narrow, "shader_1").hasSuffix("    int t1 = int(uint(as_type<ushort>(half(l2))));"))
            #expect(try `Shader.Compiler Tests`.wgsl(narrow, "shader_1").hasSuffix("    let t1 = bitcast<i32>(pack2x16float(vec2<f32>(l2, 0.0f)) & 65535u);"))
        }

        @Test
        func `An array shared by a call is as long as its longest use and starts at zero`() throws {
            let module = `Shader.Compiler Tests`.kernel(
                importing: [("shader", "local", `Shader.Compiler Tests`.place), ("shader", "local_store", Self.store), ("shader", "local_load", Self.load)],
                [.i32(1), .i32(2), .call(0), .i32(1), .localGet(0), .localGet(1), .call(1), .i32(1), .localGet(1), .call(2), .drop, .i32(1), .i32(3), .call(0), .i32(0), .i32(1), .call(0)]
            )
            #expect(
                try Shader.Compiler.metal(module).text == """
                    struct Shader_State {
                        thread uint * local0;
                        thread uint * local1;
                    };

                    static __attribute__((always_inline)) void shader_3(thread Shader_State & s, int l0, int l1) {
                        s.local1[0u] = 0u;
                        s.local1[1u] = 0u;
                        s.local1[uint(l0)] = uint(l1);
                        int t1 = int(s.local1[uint(l1)]);
                        s.local1[0u] = 0u;
                        s.local1[1u] = 0u;
                        s.local1[2u] = 0u;
                        s.local0[0u] = 0u;
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]]) {
                        uint local1[3];
                        uint local0[1];
                        Shader_State s;
                        s.local0 = local0;
                        s.local1 = local1;
                        shader_3(s, int(id.x), int(id.y));
                    }

                    """
            )
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_3") == """
                    fn shader_3(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        shader_local1[0u] = 0u;
                        shader_local1[1u] = 0u;
                        shader_local1[bitcast<u32>(l0)] = bitcast<u32>(l1);
                        let t1 = bitcast<i32>(shader_local1[bitcast<u32>(l1)]);
                        shader_local1[0u] = 0u;
                        shader_local1[1u] = 0u;
                        shader_local1[2u] = 0u;
                        shader_local0[0u] = 0u;
                    """
            )
            #expect(try Shader.Compiler.wgsl(module)["k"]?.text.contains("var<private> shader_local0: array<u32, 1>;\n\nvar<private> shader_local1: array<u32, 3>;") == true)
        }

        @Test
        func `Lanes add up in Metal, and in WGSL a row is one lane that has its own sum`() throws {
            let none = W3C.WebAssembly.Signature(parameters: [], results: [.i32])
            let module = `Shader.Compiler Tests`.kernel(
                importing: [
                    ("shader", "lane", none), ("shader", "lanes", none), ("shader", "barrier", .init(parameters: [], results: [])), ("shader", "prefix", Self.one), ("shader", "final", Self.one),
                    ("shader", "surface", .init(parameters: [.f32, .f32, .f32, .f32, .i32, .i32], results: [])),
                ],
                locals: [.f32, .f32],
                [
                    .call(0), .localSet(0), .call(1), .localSet(1), .call(2), .localGet(2), .call(3), .call(4), .localSet(2),
                    .localGet(2), .f32(0), .f32(0), .localGet(3), .localGet(0), .localGet(1), .call(5),
                ]
            )
            #expect(
                try Shader.Compiler.metal(module).text == """
                    struct Shader_State {
                        uint lane;
                        uint lanes;
                        texture2d<float, access::write> surface;
                    };

                    static __attribute__((always_inline)) void shader_6(thread Shader_State & s, int l0, int l1) {
                        float l2 = as_type<float>(0u);
                        float l3 = as_type<float>(0u);
                        int t1 = int(s.lane);
                        l0 = t1;
                        int t2 = int(s.lanes);
                        l1 = t2;
                        simdgroup_barrier(mem_flags::mem_device);
                        float t3 = simd_prefix_inclusive_sum(l2);
                        float t4 = simd_broadcast(t3, ushort(s.lanes - 1u));
                        l2 = t4;
                        s.surface.write(float4(l2, as_type<float>(0u), as_type<float>(0u), l3), uint2(uint(l0), uint(l1)));
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]], texture2d<float, access::write> surface [[texture(0)]], uint lane [[thread_index_in_simdgroup]], uint lanes [[threads_per_simdgroup]]) {
                        Shader_State s;
                        s.lane = lane;
                        s.lanes = lanes;
                        s.surface = surface;
                        shader_6(s, int(id.x), int(id.y));
                    }

                    """
            )
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_6") == """
                    fn shader_6(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var l2: f32 = 0.0f;
                        var l3: f32 = 0.0f;
                        l0 = 0i;
                        l1 = 1i;
                        textureStore(surface, vec2<u32>(0u, 1u), vec4<f32>(l2, 0.0f, 0.0f, l3));
                    """
            )
        }

        @Test
        func `A buffer is read and written by the byte and by the 64-bit word, at places known and not`() throws {
            let module = `Shader.Compiler Tests`.kernel(
                importing: [
                    ("shader", "load_byte", Self.load), ("shader", "store_byte", Self.store), ("shader", "load_wide", .init(parameters: [.i32, .i32], results: [.i64])),
                    ("shader", "store_wide", .init(parameters: [.i32, .i32, .i64], results: [])), ("shader", "load", Self.load), ("shader", "store", Self.store),
                ],
                locals: [.i64, .i64],
                [
                    .i32(0), .localGet(0), .call(0), .localSet(1), .i32(1), .localGet(0), .localGet(1), .call(1), .i32(2), .localGet(0), .call(2), .localSet(2), .i32(2), .i32(24), .call(2),
                    .localSet(3),
                    .i32(3), .localGet(0), .localGet(2), .call(3), .i32(3), .i32(16), .localGet(2), .call(3), .i32(4), .localGet(0), .call(4), .localSet(0), .i32(5), .localGet(0), .localGet(1),
                    .call(5),
                ]
            )
            #expect(
                try `Shader.Compiler Tests`.metal(module, "shader_6") == """
                    static __attribute__((always_inline)) void shader_6(thread Shader_State & s, int l0, int l1) {
                        long l2 = long(0ul);
                        long l3 = long(0ul);
                        int t1 = int(((device const uchar *)s.r0)[uint(l0)]);
                        l1 = t1;
                        ((device uchar *)s.w1)[uint(l0)] = uchar(l1);
                        long t2 = long(as_type<ulong>(((device const uint2 *)s.r2)[uint(l0) >> 3u]));
                        l2 = t2;
                        long t3 = long(as_type<ulong>(((device const uint2 *)s.r2)[3u]));
                        l3 = t3;
                        ((device uint2 *)s.w3)[uint(l0) >> 3u] = as_type<uint2>(ulong(l2));
                        ((device uint2 *)s.w3)[uint(int(16u)) >> 3u] = as_type<uint2>(ulong(l2));
                        int t4 = int(s.r4[uint(l0) >> 2u]);
                        l0 = t4;
                        s.w5[uint(l0) >> 2u] = uint(l1);
                    """
            )
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_6") == """
                    fn shader_6(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var l2: vec2<u32> = vec2<u32>(0u, 0u);
                        var l3: vec2<u32> = vec2<u32>(0u, 0u);
                        let t1 = bitcast<i32>((atomicLoad(&heap[dispatch.bases[0u].x + (bitcast<u32>(l0) >> 2u)]) >> ((bitcast<u32>(l0) & 3u) << 3u)) & 255u);
                        l1 = t1;
                        atomicAnd(&heap[dispatch.bases[0u].y + (bitcast<u32>(l0) >> 2u)], ~(255u << ((bitcast<u32>(l0) & 3u) << 3u)));
                        atomicOr(&heap[dispatch.bases[0u].y + (bitcast<u32>(l0) >> 2u)], (bitcast<u32>(l1) & 255u) << ((bitcast<u32>(l0) & 3u) << 3u));
                        let t2 = vec2<u32>(atomicLoad(&heap[dispatch.bases[0u].z + (bitcast<u32>(l0) >> 2u)]), atomicLoad(&heap[dispatch.bases[0u].z + ((bitcast<u32>(l0) >> 2u) + 1u)]));
                        l2 = t2;
                        let t3 = vec2<u32>(atomicLoad(&heap[dispatch.bases[0u].z + 6u]), atomicLoad(&heap[dispatch.bases[0u].z + 7u]));
                        l3 = t3;
                        atomicStore(&heap[dispatch.bases[0u].w + (bitcast<u32>(l0) >> 2u)], l2.x);
                        atomicStore(&heap[dispatch.bases[0u].w + ((bitcast<u32>(l0) >> 2u) + 1u)], l2.y);
                        atomicStore(&heap[dispatch.bases[0u].w + 4u], l2.x);
                        atomicStore(&heap[dispatch.bases[0u].w + 5u], l2.y);
                        let t4 = bitcast<i32>(atomicLoad(&heap[dispatch.bases[1u].x + (bitcast<u32>(l0) >> 2u)]));
                        l0 = t4;
                        atomicStore(&heap[dispatch.bases[1u].y + (bitcast<u32>(l0) >> 2u)], bitcast<u32>(l1));
                    """
            )
        }

        @Test
        func `A buffer's number passed to a function is its pointer in Metal and its base in WGSL, and each function is written once`() throws {
            var module = `Shader.Compiler Tests`.kernel(
                importing: [("shader", "load", Self.load), ("shader", "store", Self.store)],
                [.i32(1), .i32(2), .localGet(0), .call(3), .localGet(1), .call(4), .drop]
            )
            module.types.append(.init(parameters: [.i32, .i32, .i32], results: [.i32]))
            module.functions += [
                .init(
                    type: Ordinal(UInt(3)),
                    locals: [],
                    body: [
                        .localGet(0), .localGet(2), .call(0), .localSet(2), .localGet(1), .localGet(2), .localGet(2), .call(1), .localGet(1), .localGet(2), .call(0), .localGet(2), .call(4),
                    ]
                ), .init(type: Ordinal(UInt(1)), locals: [], body: [.localGet(0), .localGet(1), .numeric(.i32Mul), .return]),
            ]
            #expect(
                try Shader.Compiler.metal(module).text == """
                    struct Shader_State {
                        device const uint * r1;
                        device uint * w2;
                    };

                    static __attribute__((always_inline)) int shader_4(thread Shader_State & s, int l0, int l1) {
                        int t1 = int(uint(l0) * uint(l1));
                        return t1;
                    }

                    static __attribute__((always_inline)) int shader_3(thread Shader_State & s, device const uint * l0, device uint * l1, int l2) {
                        int t1 = int(l0[uint(l2) >> 2u]);
                        l2 = t1;
                        l1[uint(l2) >> 2u] = uint(l2);
                        int t2 = int(l1[uint(l2) >> 2u]);
                        int t3 = shader_4(s, t2, l2);
                        return t3;
                    }

                    static __attribute__((always_inline)) void shader_2(thread Shader_State & s, int l0, int l1) {
                        int t1 = shader_3(s, s.r1, s.w2, l0);
                        int t2 = shader_4(s, t1, l1);
                    }

                    kernel void k(device const uint * b1 [[buffer(1)]], device uint * b2 [[buffer(2)]], uint2 id [[thread_position_in_grid]]) {
                        Shader_State s;
                        s.r1 = b1;
                        s.w2 = b2;
                        shader_2(s, int(id.x), int(id.y));
                    }

                    """
            )
            for (name, text) in [
                (
                    "shader_2",
                    """
                    fn shader_2(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        let t1 = shader_3(dispatch.bases[0u].y, dispatch.bases[0u].z, l0);
                        let t2 = shader_4(t1, l1);
                    """
                ),
                (
                    "shader_3",
                    """
                    fn shader_3(l0: u32, l1: u32, p2: i32) -> i32 {
                        var l2: i32 = p2;
                        let t1 = bitcast<i32>(heap[l0 + (bitcast<u32>(l2) >> 2u)]);
                        l2 = t1;
                        heap[l1 + (bitcast<u32>(l2) >> 2u)] = bitcast<u32>(l2);
                        let t2 = bitcast<i32>(heap[l1 + (bitcast<u32>(l2) >> 2u)]);
                        let t3 = shader_4(t2, l2);
                        return t3;
                    """
                ),
                (
                    "shader_4",
                    """
                    fn shader_4(p0: i32, p1: i32) -> i32 {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        let t1 = bitcast<i32>(bitcast<u32>(l0) * bitcast<u32>(l1));
                        return t1;
                    """
                ),
            ] {
                #expect(try `Shader.Compiler Tests`.wgsl(module, name) == text)
            }
        }

        static func reading(_ body: [Instruction], calling others: [[Instruction]]) -> Module {
            var module = `Shader.Compiler Tests`.kernel(
                importing: [("shader", "load", Self.load), ("shader", "store", Self.store)],
                [.i32(1), .localGet(0), .call(3), .drop]
            )
            module.functions += ([body] + others).map { .init(type: Ordinal(UInt(1)), locals: [], body: $0) }
            return module
        }

        @Test
        func `A buffer's number given for a parameter that nothing reads is zero, however many calls hand it on`() throws {
            let module = Self.reading(
                [.localGet(0), .localGet(1), .call(0), .localGet(0), .call(4)],
                calling: [[.localGet(0), .localGet(1), .call(5)], [.localGet(0)]]
            )
            #expect(
                try `Shader.Compiler Tests`.metal(module, "shader_3") == """
                    static __attribute__((always_inline)) int shader_3(thread Shader_State & s, device const uint * l0, int l1) {
                        int t1 = int(l0[uint(l1) >> 2u]);
                        int t2 = shader_4(s, t1, int(0u));
                        return t2;
                    """
            )
            #expect(
                try `Shader.Compiler Tests`.metal(module, "shader_4") == """
                    static __attribute__((always_inline)) int shader_4(thread Shader_State & s, int l0, int l1) {
                        int t1 = shader_5(s, l0, int(0u));
                        return t1;
                    """
            )
            #expect(
                try `Shader.Compiler Tests`.wgsl(module, "shader_3") == """
                    fn shader_3(l0: u32, p1: i32) -> i32 {
                        var l1: i32 = p1;
                        let t1 = bitcast<i32>(heap[l0 + (bitcast<u32>(l1) >> 2u)]);
                        let t2 = shader_4(t1, 0i);
                        return t2;
                    """
            )
        }

        @Test
        func `A buffer's number stays its pointer while a block runs`() throws {
            let module = Self.reading(
                [.localGet(0), .localGet(1), .call(0), .localGet(0), .block(.empty, [.nop]), .call(4)],
                calling: [[.localGet(0)]]
            )
            #expect(!(try `Shader.Compiler Tests`.metal(module, "shader_3")).contains("= l0;"))
        }

        @Test
        func `A buffer's number that a function reads as an integer is refused, in both languages`() {
            let module = Self.reading([.localGet(0), .localGet(1), .call(0), .localGet(0), .call(4)], calling: [[.localGet(0), .localGet(1), .numeric(.i32Add)]])
            #expect(throws: Shader.Compiler.Error.constant(function: 3)) { try Shader.Compiler.metal(module) }
            #expect(throws: Shader.Compiler.Error.constant(function: 3)) { try Shader.Compiler.wgsl(module) }
        }
    }
}
