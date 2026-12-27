import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    static var stages: Module {
        var module = Module()
        module.types = [
            .init(parameters: [.i32, .i32], results: []),
            .init(parameters: [.f32, .f32], results: []),
            .init(parameters: [.f32, .f32, .f32, .f32], results: []),
            .init(parameters: [.i32, .f32, .f32, .f32, .f32], results: []),
            .init(parameters: [.i32, .i32, .i32, .i32, .i32], results: []),
            .init(parameters: [.i32, .f32, .f32], results: []),
            .init(parameters: [.i32], results: [.f32]),
            .init(parameters: [.i32, .i32], results: [.i32]),
            .init(parameters: [.i32, .f32], results: []),
            .init(parameters: [.i32, .i32, .i32], results: []),
            .init(parameters: [.i32, .f32, .f32, .f32, .f32, .i32, .i32], results: []),
        ]
        let names: [(String, Int)] = [
            ("position", 2), ("vary", 3), ("vary_flat", 4), ("texture_sample", 5), ("texel", 6), ("varying_flat", 7), ("result", 8),
            ("texture_load", 9), ("texture_store", 10), ("load", 7),
        ]
        module.imports = names.map { .init(module: "shader", name: $0.0, kind: .function($0.1)) }
        let one: UInt32 = 0x3F80_0000
        let corner: [Instruction] = [
            .f32(one), .f32(0), .f32(0), .f32(one), .call(0),
            .i32(0), .f32(one), .f32(0), .f32(0), .f32(0), .call(1),
            .i32(2), .localGet(1), .i32(4), .i32(8), .call(9), .i32(0), .i32(0), .call(2),
        ]
        var pixel: [Instruction] = [.i32(3), .localGet(0), .localGet(1), .call(3), .i32(2), .i32(0), .call(5), .drop]
        pixel += (Int32(0)..<4).flatMap { component -> [Instruction] in [.i32(component), .i32(component), .call(4), .call(6)] }
        var copy: [Instruction] = [.i32(1), .localGet(0), .localGet(1), .call(7), .i32(5)]
        copy += (Int32(0)..<4).flatMap { component -> [Instruction] in [.i32(component), .call(4)] }
        copy += [.localGet(0), .localGet(1), .call(8)]
        module.functions = [
            .init(type: Ordinal(UInt(0)), locals: [], body: corner), .init(type: Ordinal(UInt(1)), locals: [], body: pixel), .init(type: Ordinal(UInt(0)), locals: [], body: copy),
        ]
        module.exports = [
            .init(name: "vertex_blit", kind: .function, index: Ordinal(UInt(10))), .init(name: "fragment_blit", kind: .function, index: Ordinal(UInt(11))),
            .init(name: "kernel_copy", kind: .function, index: Ordinal(UInt(12))),
        ]
        return module
    }

    @Suite
    struct Stage {
        @Test
        func `A vertex stage in WGSL reads the heap only, and gives its position and what it hands on at each place`() throws {
            let text = try Shader.Compiler.wgsl(`Shader.Compiler Tests`.stages)["vertex_blit"]?.text ?? ""
            #expect(text.contains("@group(0) @binding(0) var<storage, read> heap: array<u32>;"))
            #expect(text.contains("shader_position = vec4<f32>(0x1.0p0f, 0.0f, 0.0f, 0x1.0p0f);"))
            #expect(text.contains("shader_f2 = vec4<u32>(bitcast<u32>(l1), bitcast<u32>(t1), 0u, 0u);"))
            #expect(
                text.hasSuffix(
                    """
                    struct Shader_Handed {
                        @builtin(position) position: vec4<f32>,
                        @location(0) v0: vec4<f32>,
                        @location(2) @interpolate(flat) f2: vec4<u32>,
                    }

                    @vertex
                    fn vertex_blit(@builtin(vertex_index) corner: u32, @builtin(instance_index) instance: u32) -> Shader_Handed {
                        shader_10(i32(corner), i32(instance));
                        return Shader_Handed(shader_position, shader_v0, shader_f2);
                    }

                    """
                )
            )
        }

        @Test
        func `A fragment stage in WGSL samples a texture of group 1 in the texture's own measure, and gives a colour`() throws {
            let text = try Shader.Compiler.wgsl(`Shader.Compiler Tests`.stages)["fragment_blit"]?.text ?? ""
            #expect(text.contains("@group(0) @binding(4) var shader_sampler: sampler;"))
            #expect(text.contains("@group(1) @binding(3) var shader_texture3: texture_2d<f32>;"))
            #expect(
                text.contains(
                    "shader_texel = textureSampleLevel(shader_texture3, shader_sampler, vec2<f32>(l0, l1) / vec2<f32>(textureDimensions(shader_texture3)), 0.0f);"
                )
            )
            #expect(
                text.hasSuffix(
                    """
                    @fragment
                    fn fragment_blit(@builtin(position) at: vec4<f32>, @location(2) @interpolate(flat) f2: vec4<u32>) -> @location(0) vec4<f32> {
                        shader_f2 = f2;
                        shader_11(at.x, at.y);
                        return shader_color;
                    }

                    """
                )
            )
        }

        @Test
        func `A kernel in WGSL reads one texture at a place and writes another`() throws {
            let text = try Shader.Compiler.wgsl(`Shader.Compiler Tests`.stages)["copy"]?.text ?? ""
            #expect(text.contains("@group(1) @binding(5) var shader_texture5: texture_storage_2d<rgba16float, write>;"))
            #expect(text.contains("shader_texel = textureLoad(shader_texture1, vec2<u32>(bitcast<u32>(l0), bitcast<u32>(l1)), 0i);"))
            #expect(text.contains("textureStore(shader_texture5, vec2<u32>(bitcast<u32>(l0), bitcast<u32>(l1)), vec4<f32>(t1, t2, t3, t4));"))
        }

        @Test
        func `Stages in Metal's language take their textures one after the surface's place, and hand on a structure`() throws {
            let text = try Shader.Compiler.metal(`Shader.Compiler Tests`.stages).text
            #expect(
                text.contains(
                    """
                    struct Shader_Handed_blit {
                        float4 position [[position]];
                        float4 v0 [[user(locn0)]];
                        uint4 f2 [[user(locn2), flat]];
                    };

                    vertex Shader_Handed_blit vertex_blit(uint corner [[vertex_id]], uint instance [[instance_id]], device const uint * b4 [[buffer(4)]]) {
                    """
                )
            )
            #expect(
                text.contains(
                    "fragment float4 fragment_blit(Shader_Taken_blit taken [[stage_in]], texture2d<float> t3 [[texture(4)]], sampler between [[sampler(0)]]) {"
                )
            )
            #expect(text.contains("s.texel = s.t3.sample(s.between, float2(l0, l1) / float2(s.t3.get_width(), s.t3.get_height()));"))
            #expect(text.contains("kernel void copy(texture2d<float> t1 [[texture(2)]], texture2d<float, access::write> u5 [[texture(6)]], uint2 id [[thread_position_in_grid]]) {"))
            #expect(text.contains("    float4 v0;\n    uint4 f2;\n"))
        }

        @Test
        func `Stages of one module that hand on the same places share them, each with a structure of its own`() throws {
            var module = Module()
            module.types = [
                .init(parameters: [.i32, .i32], results: []), .init(parameters: [.f32, .f32], results: []), .init(parameters: [.f32, .f32, .f32, .f32], results: []),
                .init(parameters: [.i32, .f32, .f32, .f32, .f32], results: []), .init(parameters: [.i32, .i32], results: [.f32]), .init(parameters: [.i32, .f32], results: []),
            ]
            module.imports = [("position", 2), ("vary", 3), ("varying", 4), ("result", 5)].map { .init(module: "shader", name: $0.0, kind: .function($0.1)) }
            let corner: [Instruction] = [.f32(0), .f32(0), .f32(0), .f32(0), .call(0)] + [Int32(1), 0].flatMap { [Instruction.i32($0), .f32(0), .f32(0), .f32(0), .f32(0), .call(1)] }
            let pixel = (Int32(0)..<4).flatMap { [Instruction.i32($0), .i32($0 % 2), .i32($0), .call(2), .call(3)] }
            module.functions = [0, 0, 1, 1].enumerated().map { .init(type: Ordinal(UInt($1)), locals: [], body: $0 < 2 ? corner : pixel) }
            module.exports = ["vertex_a", "vertex_b", "fragment_a", "fragment_b"].enumerated().map { .init(name: $1, kind: .function, index: Ordinal(UInt($0 + 4))) }
            let text = try Shader.Compiler.metal(module).text
            #expect(
                `Shader.Compiler Tests`.function("fragment_a", in: text) == """
                    fragment float4 fragment_a(Shader_Taken_a taken [[stage_in]]) {
                        Shader_State s;
                        s.v0 = taken.v0;
                        s.v1 = taken.v1;
                        shader_6(s, taken.position.x, taken.position.y);
                        return float4(s.result0, s.result1, s.result2, s.result3);
                    """
            )
            #expect(
                `Shader.Compiler Tests`.function("vertex_b", in: text) == """
                    vertex Shader_Handed_b vertex_b(uint corner [[vertex_id]], uint instance [[instance_id]]) {
                        Shader_State s;
                        shader_5(s, int(corner), int(instance));
                        Shader_Handed_b handed;
                        handed.position = s.position;
                        handed.v0 = s.v0;
                        handed.v1 = s.v1;
                        return handed;
                    """
            )
            #expect(text.contains("struct Shader_State {\n    float4 position;\n    float4 v0;\n    float4 v1;\n    float result0;"))
            #expect(text.contains("struct Shader_Taken_b {\n    float4 position [[position]];\n    float4 v0 [[user(locn0)]];\n    float4 v1 [[user(locn1)]];\n};"))
            #expect(
                try `Shader.Compiler Tests`.function("shader_6", in: Shader.Compiler.wgsl(module)["fragment_a"]?.text) == """
                    fn shader_6(p0: f32, p1: f32) {
                        var l0: f32 = p0;
                        var l1: f32 = p1;
                        let t1 = shader_v0[0u];
                        shader_color[0u] = t1;
                        let t2 = shader_v1[1u];
                        shader_color[1u] = t2;
                        let t3 = shader_v0[2u];
                        shader_color[2u] = t3;
                        let t4 = shader_v1[3u];
                        shader_color[3u] = t4;
                    """
            )
            #expect(
                try `Shader.Compiler Tests`.function("fragment_a", in: Shader.Compiler.wgsl(module)["fragment_a"]?.text) == """
                    fn fragment_a(@builtin(position) at: vec4<f32>, @location(0) v0: vec4<f32>, @location(1) v1: vec4<f32>) -> @location(0) vec4<f32> {
                        shader_v0 = v0;
                        shader_v1 = v1;
                        shader_6(at.x, at.y);
                        return shader_color;
                    """
            )
        }

        @Test
        func `A stage that writes a buffer is refused by name`() {
            var module = `Shader.Compiler Tests`.stages
            module.imports.append(.init(module: "shader", name: "store", kind: .function(9)))
            module.functions = module.functions.map { function in
                var function = function
                function.body = function.body.map { instruction in
                    if case .call(let callee) = instruction, callee >= 10 { return .call(callee + 1) }
                    return instruction
                }
                return function
            }
            module.exports = module.exports.map { .init(name: $0.name, kind: $0.kind, index: Ordinal(UInt($0.index + 1))) }
            module.functions[0].body += [.i32(4), .i32(0), .i32(1), .call(10)]
            #expect(throws: Shader.Compiler.Error.stage(entry: "vertex_blit")) { _ = try Shader.Compiler.wgsl(module) }
            #expect(throws: Shader.Compiler.Error.stage(entry: "vertex_blit")) { _ = try Shader.Compiler.metal(module) }
        }

        @Test
        func `The stages of a module are one text in Metal's language, whole`() throws {
            #expect(
                try Shader.Compiler.metal(`Shader.Compiler Tests`.stages).text == """
                    struct Shader_State {
                        device const uint * r4;
                        texture2d<float> t1;
                        texture2d<float> t3;
                        texture2d<float, access::write> u5;
                        sampler between;
                        float4 texel;
                        float4 position;
                        float4 v0;
                        uint4 f2;
                        float result0;
                        float result1;
                        float result2;
                        float result3;
                    };

                    static __attribute__((always_inline)) void shader_10(thread Shader_State & s, int l0, int l1) {
                        s.position = float4(as_type<float>(1065353216u), as_type<float>(0u), as_type<float>(0u), as_type<float>(1065353216u));
                        s.v0 = float4(as_type<float>(1065353216u), as_type<float>(0u), as_type<float>(0u), as_type<float>(0u));
                        int t1 = int(s.r4[2u]);
                        s.f2 = uint4(uint(l1), uint(t1), uint(int(0u)), uint(int(0u)));
                    }

                    static __attribute__((always_inline)) void shader_11(thread Shader_State & s, float l0, float l1) {
                        s.texel = s.t3.sample(s.between, float2(l0, l1) / float2(s.t3.get_width(), s.t3.get_height()));
                        int t1 = int(s.f2[0u]);
                        float t2 = s.texel[0u];
                        s.result0 = t2;
                        float t3 = s.texel[1u];
                        s.result1 = t3;
                        float t4 = s.texel[2u];
                        s.result2 = t4;
                        float t5 = s.texel[3u];
                        s.result3 = t5;
                    }

                    static __attribute__((always_inline)) void shader_12(thread Shader_State & s, int l0, int l1) {
                        s.texel = s.t1.read(uint2(uint(l0), uint(l1)));
                        float t1 = s.texel[0u];
                        float t2 = s.texel[1u];
                        float t3 = s.texel[2u];
                        float t4 = s.texel[3u];
                        s.u5.write(float4(t1, t2, t3, t4), uint2(uint(l0), uint(l1)));
                    }

                    struct Shader_Handed_blit {
                        float4 position [[position]];
                        float4 v0 [[user(locn0)]];
                        uint4 f2 [[user(locn2), flat]];
                    };

                    vertex Shader_Handed_blit vertex_blit(uint corner [[vertex_id]], uint instance [[instance_id]], device const uint * b4 [[buffer(4)]]) {
                        Shader_State s;
                        s.r4 = b4;
                        shader_10(s, int(corner), int(instance));
                        Shader_Handed_blit handed;
                        handed.position = s.position;
                        handed.v0 = s.v0;
                        handed.f2 = s.f2;
                        return handed;
                    }

                    struct Shader_Taken_blit {
                        float4 position [[position]];
                        uint4 f2 [[user(locn2), flat]];
                    };

                    fragment float4 fragment_blit(Shader_Taken_blit taken [[stage_in]], texture2d<float> t3 [[texture(4)]], sampler between [[sampler(0)]]) {
                        Shader_State s;
                        s.t3 = t3;
                        s.between = between;
                        s.f2 = taken.f2;
                        shader_11(s, taken.position.x, taken.position.y);
                        return float4(s.result0, s.result1, s.result2, s.result3);
                    }

                    kernel void copy(texture2d<float> t1 [[texture(2)]], texture2d<float, access::write> u5 [[texture(6)]], uint2 id [[thread_position_in_grid]]) {
                        Shader_State s;
                        s.t1 = t1;
                        s.u5 = u5;
                        shader_12(s, int(id.x), int(id.y));
                    }

                    """
            )
        }

        @Test
        func `A vertex stage and a kernel are each a whole module in WGSL`() throws {
            let texts = try Shader.Compiler.wgsl(`Shader.Compiler Tests`.stages)
            #expect(
                texts["vertex_blit"]?.text == """
                    struct Shader_Dispatch {
                        grid: vec4<u32>,
                        bases: array<vec4<u32>, 8>,
                    }

                    @group(0) @binding(0) var<storage, read> heap: array<u32>;

                    @group(0) @binding(1) var<uniform> dispatch: Shader_Dispatch;

                    var<private> shader_position: vec4<f32>;

                    var<private> shader_v0: vec4<f32>;

                    var<private> shader_f2: vec4<u32>;

                    fn shader_10(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        shader_position = vec4<f32>(0x1.0p0f, 0.0f, 0.0f, 0x1.0p0f);
                        shader_v0 = vec4<f32>(0x1.0p0f, 0.0f, 0.0f, 0.0f);
                        let t1 = bitcast<i32>(heap[dispatch.bases[1u].x + 2u]);
                        shader_f2 = vec4<u32>(bitcast<u32>(l1), bitcast<u32>(t1), 0u, 0u);
                    }

                    struct Shader_Handed {
                        @builtin(position) position: vec4<f32>,
                        @location(0) v0: vec4<f32>,
                        @location(2) @interpolate(flat) f2: vec4<u32>,
                    }

                    @vertex
                    fn vertex_blit(@builtin(vertex_index) corner: u32, @builtin(instance_index) instance: u32) -> Shader_Handed {
                        shader_10(i32(corner), i32(instance));
                        return Shader_Handed(shader_position, shader_v0, shader_f2);
                    }

                    """
            )
            #expect(
                texts["copy"]?.text == """
                    struct Shader_Dispatch {
                        grid: vec4<u32>,
                        bases: array<vec4<u32>, 8>,
                    }

                    @group(0) @binding(0) var<storage, read_write> heap: array<u32>;

                    @group(0) @binding(1) var<uniform> dispatch: Shader_Dispatch;

                    @group(1) @binding(1) var shader_texture1: texture_2d<f32>;

                    @group(1) @binding(5) var shader_texture5: texture_storage_2d<rgba16float, write>;

                    var<private> shader_texel: vec4<f32>;

                    fn shader_12(p0: i32, p1: i32) {
                        var l0: i32 = p0;
                        var l1: i32 = p1;
                        shader_texel = textureLoad(shader_texture1, vec2<u32>(bitcast<u32>(l0), bitcast<u32>(l1)), 0i);
                        let t1 = shader_texel[0u];
                        let t2 = shader_texel[1u];
                        let t3 = shader_texel[2u];
                        let t4 = shader_texel[3u];
                        textureStore(shader_texture5, vec2<u32>(bitcast<u32>(l0), bitcast<u32>(l1)), vec4<f32>(t1, t2, t3, t4));
                    }

                    @compute @workgroup_size(64, 1, 1)
                    fn copy(@builtin(global_invocation_id) id: vec3<u32>) {
                        if ((id.x >= dispatch.grid.x) || (id.y >= dispatch.grid.y)) {
                            return;
                        }
                        shader_12(i32(id.x), i32(id.y));
                    }

                    """
            )
        }

        static func inner(_ module: Module) -> Module {
            var module = module
            for index in module.exports.indices {
                let entry = module.exports[index].index
                let place = entry - module.imports.count
                module.exports[index].index = module.imports.count + module.functions.count
                module.functions.append(.init(type: Ordinal(UInt(module.functions[place].type)), locals: [], body: [.localGet(0), .localGet(1), .call(entry)]))
            }
            return module
        }

        @Test
        func `What a stage uses through a function it calls is its own, as if it stood in the stage`() throws {
            func outline(_ text: String?) -> [Substring] {
                (text ?? "").split(separator: "\n").filter { !$0.contains("shader_1") }
            }
            let stages = `Shader.Compiler Tests`.stages
            let metal = outline(try Shader.Compiler.metal(Self.inner(stages)).text)
            #expect(outline(try Shader.Compiler.metal(stages).text).filter { !metal.contains($0) } == [])
            let texts = try Shader.Compiler.wgsl(Self.inner(stages))
            for (name, source) in try Shader.Compiler.wgsl(stages) {
                let whole = outline(texts[name]?.text)
                #expect(outline(source.text).filter { !whole.contains($0) } == [], "\(name)")
            }
        }
    }
}
