import Byte
import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    @Suite
    struct Memory {
        static let near = W3C.WebAssembly.Instruction.Address(offset: 8, alignment: 2)
        static let odd = W3C.WebAssembly.Instruction.Address(offset: 3, alignment: 0)

        static func stacked(_ body: [Instruction]) -> Module {
            let frame: [Instruction] = [.globalGet(0), .i32(32), .numeric(.i32Sub), .localTee(2), .globalSet(0)]
            var module = `Shader.Compiler Tests`.kernel(locals: [.i32, .i64, .f32], frame + body)
            module.globals = [.init(kind: .init(value: .i32, mutable: true), initial: [.i32(1024)])]
            module.data = [.init(memory: Ordinal(UInt(0)), offset: [.i32(2048)], bytes: [1, 2, 3, 4].map { Byte(bitPattern: $0) })]
            return module
        }

        static func after(_ text: String) -> String {
            let lines = text.split(separator: "\n").drop { !$0.hasSuffix("g0 = l2;") }
            return lines.dropFirst().joined(separator: "\n")
        }

        static func metal(_ body: [Instruction]) throws -> String { after(try `Shader.Compiler Tests`.metal(stacked(body), "shader_0")) }

        static func wgsl(_ body: [Instruction]) throws -> String { after(try `Shader.Compiler Tests`.wgsl(stacked(body), "shader_0")) }

        @Test
        func `Memory is the frame on the stack and the data beside it, and a byte is read and written in its word`() throws {
            let module = Self.stacked([
                .localGet(0), .localGet(0), .load(.i32Load8U, Self.odd), .store(.i32Store8, Self.odd), .localGet(2), .localGet(2), .load(.i32Load, Self.near), .store(.i32Store, Self.near),
            ])
            #expect(
                try Shader.Compiler.metal(module).text == """
                    struct Shader_State {
                        thread uint * memory;
                        int g0;
                    };

                    constant uint shader_image[1] = {67305985u};

                    static inline uint shader_load(thread Shader_State & s, uint at) {
                        if ((at - 992u) < 32u) {
                            return s.memory[(at - 992u) >> 2u];
                        }
                        return (((at - 2048u) >> 2u) < 1u) ? shader_image[(at - 2048u) >> 2u] : 0u;
                    }

                    static inline uint shader_load_byte(thread Shader_State & s, uint at) {
                        return (shader_load(s, at & 4294967292u) >> ((at & 3u) << 3u)) & 255u;
                    }

                    static inline uint shader_load_stack(thread Shader_State & s, uint at) {
                        return s.memory[(at - 992u) >> 2u];
                    }

                    static inline void shader_store(thread Shader_State & s, uint at, uint value) {
                        if ((at - 992u) < 32u) {
                            s.memory[(at - 992u) >> 2u] = value;
                        }
                    }

                    static inline void shader_store_byte(thread Shader_State & s, uint at, uint value) {
                        shader_store(s, at & 4294967292u, (shader_load(s, at & 4294967292u) & (~(255u << ((at & 3u) << 3u)))) | ((value & 255u) << ((at & 3u) << 3u)));
                    }

                    static inline void shader_store_stack(thread Shader_State & s, uint at, uint value) {
                        s.memory[(at - 992u) >> 2u] = value;
                    }

                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        int l2 = int(0u);
                        long l3 = long(0ul);
                        float l4 = as_type<float>(0u);
                        int t1 = s.g0;
                        int t2 = int(uint(t1) - 32u);
                        l2 = t2;
                        s.g0 = l2;
                        int t3 = int(shader_load_byte(s, uint(l0) + 3u));
                        shader_store_byte(s, uint(l0) + 3u, uint(t3));
                        int t4 = int(shader_load_stack(s, uint(l2) + 8u));
                        shader_store_stack(s, uint(l2) + 8u, uint(t4));
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]]) {
                        uint memory[8];
                        Shader_State s;
                        s.memory = memory;
                        s.g0 = int(1024u);
                        shader_0(s, int(id.x), int(id.y));
                    }

                    """
            )
            #expect(
                try Shader.Compiler.wgsl(module)["k"]?.text == """
                    struct Shader_Dispatch {
                        grid: vec4<u32>,
                        bases: array<vec4<u32>, 8>,
                    }

                    @group(0) @binding(0) var<storage, read_write> heap: array<u32>;

                    @group(0) @binding(1) var<uniform> dispatch: Shader_Dispatch;

                    @group(0) @binding(2) var<storage, read> image: array<u32>;

                    var<private> shader_memory: array<u32, 8>;

                    var<private> shader_g0: i32;

                    fn shader_load(at: u32) -> u32 {
                        if ((at - 992u) < 32u) {
                            return shader_memory[(at - 992u) >> 2u];
                        }
                        if (((at - 2048u) >> 2u) < 1u) {
                            return image[(at - 2048u) >> 2u];
                        }
                        return 0u;
                    }

                    fn shader_store(at: u32, value: u32) {
                        if ((at - 992u) < 32u) {
                            shader_memory[(at - 992u) >> 2u] = value;
                        }
                    }

                    fn shader_load_byte(at: u32) -> u32 {
                        return (shader_load(at & 4294967292u) >> ((at & 3u) << 3u)) & 255u;
                    }

                    fn shader_load_stack(at: u32) -> u32 {
                        return shader_memory[(at - 992u) >> 2u];
                    }

                    fn shader_store_byte(at: u32, value: u32) {
                        shader_store(at & 4294967292u, (shader_load(at & 4294967292u) & (~(255u << ((at & 3u) << 3u)))) | ((value & 255u) << ((at & 3u) << 3u)));
                    }

                    fn shader_store_stack(at: u32, value: u32) {
                        shader_memory[(at - 992u) >> 2u] = value;
                    }

                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var l2: i32 = 0i;
                        var l3: vec2<u32> = vec2<u32>(0u, 0u);
                        var l4: f32 = 0.0f;
                        let t1 = shader_g0;
                        let t2 = bitcast<i32>(bitcast<u32>(t1) - 32u);
                        l2 = t2;
                        shader_g0 = l2;
                        let t3 = bitcast<i32>(shader_load_byte(bitcast<u32>(l0) + 3u));
                        shader_store_byte(bitcast<u32>(l0) + 3u, bitcast<u32>(t3));
                        let t4 = bitcast<i32>(shader_load_stack(bitcast<u32>(l2) + 8u));
                        shader_store_stack(bitcast<u32>(l2) + 8u, bitcast<u32>(t4));
                    }

                    @compute @workgroup_size(64, 1, 1)
                    fn k(@builtin(global_invocation_id) id: vec3<u32>) {
                        if ((id.x >= dispatch.grid.x) || (id.y >= dispatch.grid.y)) {
                            return;
                        }
                        shader_g0 = 1024i;
                        shader_0(i32(id.x), i32(id.y));
                    }

                    """
            )
        }

        @Test
        func `A load takes as many bytes as its width, a whole word where it is aligned, and keeps the sign where it says so`() throws {
            var loads = W3C.WebAssembly.Instruction.Load.allCases.filter { $0 != .f64Load }.flatMap { [Instruction.localGet(0), .load($0, Self.odd), .drop] }
            loads += [.localGet(2), .load(.i32Load, Self.near), .drop, .localGet(0), .load(.f32Load, Self.near), .drop, .i32(2048), .load(.i64Load, Self.near), .drop]
            #expect(
                try Self.metal(loads) == """
                        int t3 = int(((shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)) | (shader_load_byte(s, uint(l0) + 5u) << 16u)) | (shader_load_byte(s, uint(l0) + 6u) << 24u));
                        long t4 = long(ulong(((shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)) | (shader_load_byte(s, uint(l0) + 5u) << 16u)) | (shader_load_byte(s, uint(l0) + 6u) << 24u)) | (ulong(((shader_load_byte(s, uint(l0) + 7u) | (shader_load_byte(s, uint(l0) + 8u) << 8u)) | (shader_load_byte(s, uint(l0) + 9u) << 16u)) | (shader_load_byte(s, uint(l0) + 10u) << 24u)) << 32u));
                        float t5 = as_type<float>(((shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)) | (shader_load_byte(s, uint(l0) + 5u) << 16u)) | (shader_load_byte(s, uint(l0) + 6u) << 24u));
                        int t6 = int(char(shader_load_byte(s, uint(l0) + 3u)));
                        int t7 = int(shader_load_byte(s, uint(l0) + 3u));
                        int t8 = int(short(shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)));
                        int t9 = int(shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u));
                        long t10 = long(char(shader_load_byte(s, uint(l0) + 3u)));
                        long t11 = long(shader_load_byte(s, uint(l0) + 3u));
                        long t12 = long(short(shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)));
                        long t13 = long(shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u));
                        long t14 = long(int(((shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)) | (shader_load_byte(s, uint(l0) + 5u) << 16u)) | (shader_load_byte(s, uint(l0) + 6u) << 24u)));
                        long t15 = long(((shader_load_byte(s, uint(l0) + 3u) | (shader_load_byte(s, uint(l0) + 4u) << 8u)) | (shader_load_byte(s, uint(l0) + 5u) << 16u)) | (shader_load_byte(s, uint(l0) + 6u) << 24u));
                        int t16 = int(shader_load_stack(s, uint(l2) + 8u));
                        float t17 = as_type<float>(shader_load(s, uint(l0) + 8u));
                        long t18 = long(ulong(shader_load(s, uint(int(2048u)) + 8u)) | (ulong(shader_load(s, uint(int(2048u)) + 12u)) << 32u));
                    """
            )
            #expect(
                try Self.wgsl(loads) == """
                        let t3 = bitcast<i32>(((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 5u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 6u) << 24u));
                        let t4 = vec2<u32>(((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 5u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 6u) << 24u), ((shader_load_byte(bitcast<u32>(l0) + 7u) | (shader_load_byte(bitcast<u32>(l0) + 8u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 9u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 10u) << 24u));
                        let t5 = bitcast<f32>(((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 5u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 6u) << 24u));
                        let t6 = bitcast<i32>(shader_load_byte(bitcast<u32>(l0) + 3u) << 24u) >> 24u;
                        let t7 = bitcast<i32>(shader_load_byte(bitcast<u32>(l0) + 3u));
                        let t8 = bitcast<i32>((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) << 16u) >> 16u;
                        let t9 = bitcast<i32>(shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u));
                        let t10 = shader_i64_extend_s(bitcast<i32>(shader_load_byte(bitcast<u32>(l0) + 3u) << 24u) >> 24u);
                        let t11 = vec2<u32>(shader_load_byte(bitcast<u32>(l0) + 3u), 0u);
                        let t12 = shader_i64_extend_s(bitcast<i32>((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) << 16u) >> 16u);
                        let t13 = vec2<u32>(shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u), 0u);
                        let t14 = shader_i64_extend_s(bitcast<i32>(((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 5u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 6u) << 24u)));
                        let t15 = vec2<u32>(((shader_load_byte(bitcast<u32>(l0) + 3u) | (shader_load_byte(bitcast<u32>(l0) + 4u) << 8u)) | (shader_load_byte(bitcast<u32>(l0) + 5u) << 16u)) | (shader_load_byte(bitcast<u32>(l0) + 6u) << 24u), 0u);
                        let t16 = bitcast<i32>(shader_load_stack(bitcast<u32>(l2) + 8u));
                        let t17 = bitcast<f32>(shader_load(bitcast<u32>(l0) + 8u));
                        let t18 = vec2<u32>(shader_load(2056u), shader_load(2060u));
                    """
            )
        }

        @Test
        func `A store writes as many bytes as its width, and a whole word where it is aligned`() throws {
            let rows: [(store: W3C.WebAssembly.Instruction.Store, local: Int, address: W3C.WebAssembly.Instruction.Address)] = [
                (.i32Store, 1, Self.near), (.i32Store, 1, Self.odd), (.i64Store, 3, Self.near), (.f32Store, 4, Self.near), (.i32Store8, 1, Self.near), (.i32Store16, 1, Self.odd),
                (.i64Store8, 3, Self.odd),
                (.i64Store16, 3, Self.odd), (.i64Store32, 3, Self.near),
            ]
            let stores = rows.flatMap { [Instruction.localGet(0), .localGet($0.local), .store($0.store, $0.address)] } + [.localGet(2), .localGet(1), .store(.i32Store, Self.near)]
            #expect(
                try Self.metal(stores) == """
                        shader_store(s, uint(l0) + 8u, uint(l1));
                        shader_store_byte(s, uint(l0) + 3u, uint(l1));
                        shader_store_byte(s, uint(l0) + 4u, uint(l1) >> 8u);
                        shader_store_byte(s, uint(l0) + 5u, uint(l1) >> 16u);
                        shader_store_byte(s, uint(l0) + 6u, uint(l1) >> 24u);
                        shader_store(s, uint(l0) + 8u, uint(l3));
                        shader_store(s, uint(l0) + 12u, uint(ulong(l3) >> 32u));
                        shader_store(s, uint(l0) + 8u, as_type<uint>(l4));
                        shader_store_byte(s, uint(l0) + 8u, uint(l1));
                        shader_store_byte(s, uint(l0) + 3u, uint(l1));
                        shader_store_byte(s, uint(l0) + 4u, uint(l1) >> 8u);
                        shader_store_byte(s, uint(l0) + 3u, uint(l3));
                        shader_store_byte(s, uint(l0) + 3u, uint(l3));
                        shader_store_byte(s, uint(l0) + 4u, uint(l3) >> 8u);
                        shader_store(s, uint(l0) + 8u, uint(l3));
                        shader_store_stack(s, uint(l2) + 8u, uint(l1));
                    """
            )
            #expect(
                try Self.wgsl(stores) == """
                        shader_store(bitcast<u32>(l0) + 8u, bitcast<u32>(l1));
                        shader_store_byte(bitcast<u32>(l0) + 3u, bitcast<u32>(l1));
                        shader_store_byte(bitcast<u32>(l0) + 4u, bitcast<u32>(l1) >> 8u);
                        shader_store_byte(bitcast<u32>(l0) + 5u, bitcast<u32>(l1) >> 16u);
                        shader_store_byte(bitcast<u32>(l0) + 6u, bitcast<u32>(l1) >> 24u);
                        shader_store(bitcast<u32>(l0) + 8u, l3.x);
                        shader_store(bitcast<u32>(l0) + 12u, l3.y);
                        shader_store(bitcast<u32>(l0) + 8u, bitcast<u32>(l4));
                        shader_store_byte(bitcast<u32>(l0) + 8u, bitcast<u32>(l1));
                        shader_store_byte(bitcast<u32>(l0) + 3u, bitcast<u32>(l1));
                        shader_store_byte(bitcast<u32>(l0) + 4u, bitcast<u32>(l1) >> 8u);
                        shader_store_byte(bitcast<u32>(l0) + 3u, l3.x);
                        shader_store_byte(bitcast<u32>(l0) + 3u, l3.x);
                        shader_store_byte(bitcast<u32>(l0) + 4u, l3.x >> 8u);
                        shader_store(bitcast<u32>(l0) + 8u, l3.x);
                        shader_store_stack(bitcast<u32>(l2) + 8u, bitcast<u32>(l1));
                    """
            )
        }

        @Test
        func `Filling a known part of the frame with zero is one store for each word, and any other is a loop over bytes`() throws {
            let known: [Instruction] = [.localGet(2), .i32(0), .i32(8), .memoryFill(0)]
            #expect(
                try Self.metal(known) == """
                        uint t3 = 0u;
                        shader_store_stack(s, uint(l2), 0u);
                        shader_store_stack(s, uint(l2) + 4u, 0u);
                    """
            )
            #expect(
                try Self.wgsl(known) == """
                        var t3: u32 = 0u;
                        shader_store_stack(bitcast<u32>(l2), 0u);
                        shader_store_stack(bitcast<u32>(l2) + 4u, 0u);
                    """
            )
            let other: [Instruction] = [.localGet(0), .localGet(1), .i32(3), .memoryFill(0)]
            #expect(
                try Self.metal(other) == """
                        uint t3 = 0u;
                        while (t3 < uint(int(3u))) {
                            shader_store_byte(s, uint(l0) + t3, uint(l1));
                            t3 = t3 + 1u;
                        }
                    """
            )
            #expect(
                try Self.wgsl(other) == """
                        var t3: u32 = 0u;
                        loop {
                            if (!(t3 < 3u)) {
                                break;
                            }
                            shader_store_byte(bitcast<u32>(l0) + t3, bitcast<u32>(l1));
                            t3 = t3 + 1u;
                        }
                    """
            )
        }

        @Test
        func `Copying within the frame reads all words first, and any other copy runs backwards where its places overlap`() throws {
            let known: [Instruction] = [.localGet(2), .localGet(2), .i32(16), .numeric(.i32Add), .i32(8), .memoryCopy(to: 0, from: 0)]
            #expect(
                try Self.metal(known) == """
                        int t3 = int(uint(l2) + 16u);
                        uint t4 = 0u;
                        uint t5 = shader_load_stack(s, uint(t3));
                        uint t6 = shader_load_stack(s, uint(t3) + 4u);
                        shader_store_stack(s, uint(l2), t5);
                        shader_store_stack(s, uint(l2) + 4u, t6);
                    """
            )
            #expect(
                try Self.wgsl(known) == """
                        let t3 = bitcast<i32>(bitcast<u32>(l2) + 16u);
                        var t4: u32 = 0u;
                        let t5 = shader_load_stack(bitcast<u32>(t3));
                        let t6 = shader_load_stack(bitcast<u32>(t3) + 4u);
                        shader_store_stack(bitcast<u32>(l2), t5);
                        shader_store_stack(bitcast<u32>(l2) + 4u, t6);
                    """
            )
            let other: [Instruction] = [.localGet(0), .localGet(1), .i32(8), .memoryCopy(to: 0, from: 0)]
            #expect(
                try Self.metal(other) == """
                        uint t3 = 0u;
                        while (t3 < uint(int(8u))) {
                            shader_store_byte(s, uint(l0) + ((uint(l1) < uint(l0)) ? ((uint(int(8u)) - 1u) - t3) : t3), shader_load_byte(s, uint(l1) + ((uint(l1) < uint(l0)) ? ((uint(int(8u)) - 1u) - t3) : t3)));
                            t3 = t3 + 1u;
                        }
                    """
            )
            #expect(
                try Self.wgsl(other) == """
                        var t3: u32 = 0u;
                        loop {
                            if (!(t3 < 8u)) {
                                break;
                            }
                            shader_store_byte(bitcast<u32>(l0) + select(t3, (8u - 1u) - t3, bitcast<u32>(l1) < bitcast<u32>(l0)), shader_load_byte(bitcast<u32>(l1) + select(t3, (8u - 1u) - t3, bitcast<u32>(l1) < bitcast<u32>(l0))));
                            t3 = t3 + 1u;
                        }
                    """
            )
        }

        @Test
        func `A length above half the address space is a loop, not a negative number of words`() throws {
            let huge: [Instruction] = [.localGet(2), .i32(0), .i32(-4), .memoryFill(0)]
            #expect(try Self.metal(huge).contains("while (t3 < uint(int(4294967292u))) {"))
            #expect(try Self.wgsl(huge).contains("if (!(t3 < 4294967292u)) {"))
        }

        @Test
        func `An address chosen from two in the frame is in the frame, and one with a constant's bits set stays there`() throws {
            let body: [Instruction] = [
                .localGet(2), .localGet(2), .i32(4), .numeric(.i32Or), .localGet(0), .select, .load(.i32Load, Self.near), .drop,
                .localGet(2), .localGet(1), .localGet(0), .select, .load(.i32Load, Self.near), .drop,
            ]
            #expect(
                try Self.metal(body) == """
                        int t3 = int(uint(l2) | 4u);
                        int t4 = (l0 != 0u) ? l2 : t3;
                        int t5 = int(shader_load_stack(s, uint(t4) + 8u));
                        int t6 = (l0 != 0u) ? l2 : l1;
                        int t7 = int(shader_load(s, uint(t6) + 8u));
                    """
            )
            #expect(
                try Self.wgsl(body) == """
                        let t3 = bitcast<i32>(bitcast<u32>(l2) | 4u);
                        let t4 = select(t3, l2, l0 != 0i);
                        let t5 = bitcast<i32>(shader_load_stack(bitcast<u32>(t4) + 8u));
                        let t6 = select(l1, l2, l0 != 0i);
                        let t7 = bitcast<i32>(shader_load(bitcast<u32>(t6) + 8u));
                    """
            )
        }

        @Test
        func `A global starts at its own value, and one of a kind the language lacks is never set`() throws {
            var module = `Shader.Compiler Tests`.kernel(locals: [.i64, .f32], [.globalGet(1), .localSet(2), .globalGet(2), .localSet(3), .localGet(2), .globalSet(1), .localGet(0), .globalSet(0)])
            module.globals = [
                .init(kind: .init(value: .i32, mutable: true), initial: [.i32(1024)]), .init(kind: .init(value: .i64, mutable: true), initial: [.i64(-2)]),
                .init(kind: .init(value: .f32, mutable: true), initial: [.f32(0x3F80_0000)]), .init(kind: .init(value: .f64, mutable: true), initial: [.f64(0)]),
            ]
            #expect(
                try Shader.Compiler.metal(module).text == """
                    struct Shader_State {
                        int g0;
                        long g1;
                        float g2;
                        uint g3;
                    };

                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        long l2 = long(0ul);
                        float l3 = as_type<float>(0u);
                        long t1 = s.g1;
                        l2 = t1;
                        float t2 = s.g2;
                        l3 = t2;
                        s.g1 = l2;
                        s.g0 = l0;
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]]) {
                        Shader_State s;
                        s.g0 = int(1024u);
                        s.g1 = long(18446744073709551614ul);
                        s.g2 = as_type<float>(1065353216u);
                        shader_0(s, int(id.x), int(id.y));
                    }

                    """
            )
            #expect(
                try Shader.Compiler.wgsl(module)["k"]?.text == """
                    struct Shader_Dispatch {
                        grid: vec4<u32>,
                        bases: array<vec4<u32>, 8>,
                    }

                    @group(0) @binding(0) var<storage, read_write> heap: array<u32>;

                    @group(0) @binding(1) var<uniform> dispatch: Shader_Dispatch;

                    var<private> shader_g0: i32;

                    var<private> shader_g1: vec2<u32>;

                    var<private> shader_g2: f32;

                    fn shader_0(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        var l2: vec2<u32> = vec2<u32>(0u, 0u);
                        var l3: f32 = 0.0f;
                        let t1 = shader_g1;
                        l2 = t1;
                        let t2 = shader_g2;
                        l3 = t2;
                        shader_g1 = l2;
                        shader_g0 = l0;
                    }

                    @compute @workgroup_size(64, 1, 1)
                    fn k(@builtin(global_invocation_id) id: vec3<u32>) {
                        if ((id.x >= dispatch.grid.x) || (id.y >= dispatch.grid.y)) {
                            return;
                        }
                        shader_g0 = 1024i;
                        shader_g1 = vec2<u32>(4294967294u, 4294967295u);
                        shader_g2 = 0x1.0p0f;
                        shader_0(i32(id.x), i32(id.y));
                    }

                    """
            )
        }
    }
}
