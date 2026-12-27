import Shader_Compiler
import Testing

extension `Shader.Compiler Tests` {
    @Suite
    struct Numeric {
        static let locals: [W3C.WebAssembly.Value] = [.i64, .i64, .f32, .f32]

        static let narrow: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.i32Eq, "int(l0 == l1)", "i32(l0 == l1)"),
            (.i32Ne, "int(l0 != l1)", "i32(l0 != l1)"),
            (.i32LtS, "int(l0 < l1)", "i32(l0 < l1)"),
            (.i32LtU, "int(uint(l0) < uint(l1))", "i32(bitcast<u32>(l0) < bitcast<u32>(l1))"),
            (.i32GtS, "int(l0 > l1)", "i32(l0 > l1)"),
            (.i32GtU, "int(uint(l0) > uint(l1))", "i32(bitcast<u32>(l0) > bitcast<u32>(l1))"),
            (.i32LeS, "int(l0 <= l1)", "i32(l0 <= l1)"),
            (.i32LeU, "int(uint(l0) <= uint(l1))", "i32(bitcast<u32>(l0) <= bitcast<u32>(l1))"),
            (.i32GeS, "int(l0 >= l1)", "i32(l0 >= l1)"),
            (.i32GeU, "int(uint(l0) >= uint(l1))", "i32(bitcast<u32>(l0) >= bitcast<u32>(l1))"),
            (.i32Add, "int(uint(l0) + uint(l1))", "bitcast<i32>(bitcast<u32>(l0) + bitcast<u32>(l1))"),
            (.i32Sub, "int(uint(l0) - uint(l1))", "bitcast<i32>(bitcast<u32>(l0) - bitcast<u32>(l1))"),
            (.i32Mul, "int(uint(l0) * uint(l1))", "bitcast<i32>(bitcast<u32>(l0) * bitcast<u32>(l1))"),
            (.i32DivS, "l0 / l1", "l0 / l1"),
            (.i32DivU, "int(uint(l0) / uint(l1))", "bitcast<i32>(bitcast<u32>(l0) / bitcast<u32>(l1))"),
            (.i32RemS, "l0 % l1", "l0 % l1"),
            (.i32RemU, "int(uint(l0) % uint(l1))", "bitcast<i32>(bitcast<u32>(l0) % bitcast<u32>(l1))"),
            (.i32And, "int(uint(l0) & uint(l1))", "bitcast<i32>(bitcast<u32>(l0) & bitcast<u32>(l1))"),
            (.i32Or, "int(uint(l0) | uint(l1))", "bitcast<i32>(bitcast<u32>(l0) | bitcast<u32>(l1))"),
            (.i32Xor, "int(uint(l0) ^ uint(l1))", "bitcast<i32>(bitcast<u32>(l0) ^ bitcast<u32>(l1))"),
            (.i32Shl, "int(uint(l0) << (uint(l1) & 31u))", "bitcast<i32>(bitcast<u32>(l0) << (bitcast<u32>(l1) & 31u))"),
            (.i32ShrS, "int(int(l0) >> (uint(l1) & 31u))", "l0 >> (bitcast<u32>(l1) & 31u)"),
            (.i32ShrU, "int(uint(l0) >> (uint(l1) & 31u))", "bitcast<i32>(bitcast<u32>(l0) >> (bitcast<u32>(l1) & 31u))"),
            (.i32Rotl, "int(rotate(uint(l0), uint(l1)))", "bitcast<i32>((bitcast<u32>(l0) << (bitcast<u32>(l1) & 31u)) | (bitcast<u32>(l0) >> ((32u - (bitcast<u32>(l1) & 31u)) & 31u)))"),
            (.i32Rotr, "int(rotate(uint(l0), -uint(l1)))", "bitcast<i32>((bitcast<u32>(l0) >> (bitcast<u32>(l1) & 31u)) | (bitcast<u32>(l0) << ((32u - (bitcast<u32>(l1) & 31u)) & 31u)))"),
        ]

        static let narrowAlone: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.i32Eqz, "int(l0 == 0u)", "i32(l0 == 0i)"),
            (.i32Clz, "int(clz(uint(l0)))", "bitcast<i32>(countLeadingZeros(bitcast<u32>(l0)))"),
            (.i32Ctz, "int(ctz(uint(l0)))", "bitcast<i32>(countTrailingZeros(bitcast<u32>(l0)))"),
            (.i32Popcnt, "int(popcount(uint(l0)))", "bitcast<i32>(countOneBits(bitcast<u32>(l0)))"),
            (.i64ExtendI32S, "long(l0)", "shader_i64_extend_s(l0)"),
            (.i64ExtendI32U, "long(ulong(uint(l0)))", "vec2<u32>(bitcast<u32>(l0), 0u)"),
            (.f32ConvertI32S, "float(l0)", "f32(l0)"),
            (.f32ConvertI32U, "float(uint(l0))", "f32(bitcast<u32>(l0))"),
            (.f32ReinterpretI32, "as_type<float>(l0)", "bitcast<f32>(l0)"),
            (.i32Extend8S, "int(char(l0))", "(l0 << 24u) >> 24u"),
            (.i32Extend16S, "int(short(l0))", "(l0 << 16u) >> 16u"),
        ]

        static let wide: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.i64Eq, "int(l2 == l3)", "i32((l2.x == l3.x) && (l2.y == l3.y))"),
            (.i64Ne, "int(l2 != l3)", "i32(!((l2.x == l3.x) && (l2.y == l3.y)))"),
            (.i64LtS, "int(l2 < l3)", "i32(shader_i64_lt_s(l2, l3))"),
            (.i64LtU, "int(ulong(l2) < ulong(l3))", "i32(shader_i64_lt_u(l2, l3))"),
            (.i64GtS, "int(l2 > l3)", "i32(shader_i64_lt_s(l3, l2))"),
            (.i64GtU, "int(ulong(l2) > ulong(l3))", "i32(shader_i64_lt_u(l3, l2))"),
            (.i64LeS, "int(l2 <= l3)", "i32(!shader_i64_lt_s(l3, l2))"),
            (.i64LeU, "int(ulong(l2) <= ulong(l3))", "i32(!shader_i64_lt_u(l3, l2))"),
            (.i64GeS, "int(l2 >= l3)", "i32(!shader_i64_lt_s(l2, l3))"),
            (.i64GeU, "int(ulong(l2) >= ulong(l3))", "i32(!shader_i64_lt_u(l2, l3))"),
            (.i64Add, "long(ulong(l2) + ulong(l3))", "shader_i64_add(l2, l3)"),
            (.i64Sub, "long(ulong(l2) - ulong(l3))", "shader_i64_sub(l2, l3)"),
            (.i64Mul, "long(ulong(l2) * ulong(l3))", "shader_i64_mul(l2, l3)"),
            (.i64DivS, "l2 / l3", nil),
            (.i64DivU, "long(ulong(l2) / ulong(l3))", nil),
            (.i64RemS, "l2 % l3", nil),
            (.i64RemU, "long(ulong(l2) % ulong(l3))", nil),
            (.i64And, "long(ulong(l2) & ulong(l3))", "vec2<u32>(l2.x & l3.x, l2.y & l3.y)"),
            (.i64Or, "long(ulong(l2) | ulong(l3))", "vec2<u32>(l2.x | l3.x, l2.y | l3.y)"),
            (.i64Xor, "long(ulong(l2) ^ ulong(l3))", "vec2<u32>(l2.x ^ l3.x, l2.y ^ l3.y)"),
            (.i64Shl, "long(ulong(l2) << (uint(l3) & 63u))", "shader_i64_shl(l2, l3.x)"),
            (.i64ShrS, "long(long(l2) >> (uint(l3) & 63u))", "shader_i64_shr_s(l2, l3.x)"),
            (.i64ShrU, "long(ulong(l2) >> (uint(l3) & 63u))", "shader_i64_shr_u(l2, l3.x)"),
            (
                .i64Rotl, "long(rotate(ulong(l2), ulong(l3)))",
                "vec2<u32>(shader_i64_shl(l2, l3.x).x | shader_i64_shr_u(l2, (64u - (l3.x & 63u)) & 63u).x, shader_i64_shl(l2, l3.x).y | shader_i64_shr_u(l2, (64u - (l3.x & 63u)) & 63u).y)"
            ),
            (
                .i64Rotr, "long(rotate(ulong(l2), -ulong(l3)))",
                "vec2<u32>(shader_i64_shr_u(l2, l3.x).x | shader_i64_shl(l2, (64u - (l3.x & 63u)) & 63u).x, shader_i64_shr_u(l2, l3.x).y | shader_i64_shl(l2, (64u - (l3.x & 63u)) & 63u).y)"
            ),
        ]

        static let wideAlone: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.i64Eqz, "int(l2 == 0ul)", "i32((l2.x | l2.y) == 0u)"),
            (.i64Clz, "long(clz(ulong(l2)))", "shader_i64_clz(l2)"),
            (.i64Ctz, "long(ctz(ulong(l2)))", "shader_i64_ctz(l2)"),
            (.i64Popcnt, "long(popcount(ulong(l2)))", "vec2<u32>(countOneBits(l2.x) + countOneBits(l2.y), 0u)"),
            (.i32WrapI64, "int(uint(ulong(l2)))", "bitcast<i32>(l2.x)"),
            (.f32ConvertI64S, "float(l2)", "shader_f32_convert_i64_s(l2)"),
            (.f32ConvertI64U, "float(ulong(l2))", "shader_f32_convert_i64_u(l2)"),
            (.i64Extend8S, "long(char(l2))", "shader_i64_extend_s((bitcast<i32>(l2.x) << 24u) >> 24u)"),
            (.i64Extend16S, "long(short(l2))", "shader_i64_extend_s((bitcast<i32>(l2.x) << 16u) >> 16u)"),
            (.i64Extend32S, "long(int(l2))", "shader_i64_extend_s(bitcast<i32>(l2.x))"),
        ]

        static let float: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.f32Eq, "int(l4 == l5)", "i32(l4 == l5)"),
            (.f32Ne, "int(l4 != l5)", "i32(l4 != l5)"),
            (.f32Lt, "int(l4 < l5)", "i32(l4 < l5)"),
            (.f32Gt, "int(l4 > l5)", "i32(l4 > l5)"),
            (.f32Le, "int(l4 <= l5)", "i32(l4 <= l5)"),
            (.f32Ge, "int(l4 >= l5)", "i32(l4 >= l5)"),
            (.f32Add, "l4 + l5", "l4 + l5"),
            (.f32Sub, "l4 - l5", "l4 - l5"),
            (.f32Mul, "l4 * l5", "l4 * l5"),
            (.f32Div, "l4 / l5", "l4 / l5"),
            (.f32Min, "shader_min(l4, l5)", "shader_min(l4, l5)"),
            (.f32Max, "shader_max(l4, l5)", "shader_max(l4, l5)"),
            (.f32Copysign, "copysign(l4, l5)", "bitcast<f32>((bitcast<u32>(l4) & 2147483647u) | (bitcast<u32>(l5) & 2147483648u))"),
        ]

        static let floatAlone: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)] = [
            (.f32Abs, "as_type<float>(as_type<uint>(l4) & 2147483647u)", "bitcast<f32>(bitcast<u32>(l4) & 2147483647u)"),
            (.f32Neg, "as_type<float>(as_type<uint>(l4) ^ 2147483648u)", "bitcast<f32>(bitcast<u32>(l4) ^ 2147483648u)"),
            (.f32Ceil, "ceil(l4)", "ceil(l4)"),
            (.f32Floor, "floor(l4)", "floor(l4)"),
            (.f32Trunc, "trunc(l4)", "trunc(l4)"),
            (.f32Nearest, "rint(l4)", "round(l4)"),
            (.f32Sqrt, "sqrt(l4)", "sqrt(l4)"),
            (.i32TruncF32S, "int(l4)", "i32(l4)"),
            (.i32TruncF32U, "int(uint(l4))", "bitcast<i32>(u32(l4))"),
            (.i64TruncF32S, "long(l4)", "shader_i64_trunc_f32_s(l4)"),
            (.i64TruncF32U, "long(ulong(l4))", "shader_i64_trunc_f32_u(l4)"),
            (.i32ReinterpretF32, "as_type<int>(l4)", "bitcast<i32>(l4)"),
        ]

        static func check(_ rows: [(numeric: W3C.WebAssembly.Instruction.Numeric, metal: String, wgsl: String?)], _ operands: [Instruction]) throws {
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel(locals: locals, operands + [.numeric(row.numeric), .drop])
                #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").hasSuffix(" t1 = \(row.metal);"), "\(row.numeric)")
                if let expected = row.wgsl {
                    #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    let t1 = \(expected);"), "\(row.numeric)")
                } else {
                    #expect(throws: Shader.Compiler.Error.instruction("\(row.numeric)", function: 0)) { try Shader.Compiler.wgsl(module) }
                }
            }
        }

        @Test
        func `Two 32-bit integers are worked on unsigned, except where the instruction is signed, and a shift counts to 31`() throws { try Self.check(Self.narrow, [.localGet(0), .localGet(1)]) }

        @Test
        func `One 32-bit integer is counted, widened, converted or read as other bits`() throws { try Self.check(Self.narrowAlone, [.localGet(0)]) }

        @Test
        func `Two 64-bit integers are one long in Metal and two words in WGSL, where division is refused`() throws { try Self.check(Self.wide, [.localGet(2), .localGet(3)]) }

        @Test
        func `One 64-bit integer is counted, narrowed or converted`() throws { try Self.check(Self.wideAlone, [.localGet(2)]) }

        @Test
        func `Two floats are worked on, with the smaller, the larger and the sign as WebAssembly has them`() throws { try Self.check(Self.float, [.localGet(4), .localGet(5)]) }

        @Test
        func `One float is rounded, converted or read as other bits`() throws { try Self.check(Self.floatAlone, [.localGet(4)]) }

        @Test
        func `The smaller and the larger float bring the function that makes a NaN`() throws {
            for numeric in [W3C.WebAssembly.Instruction.Numeric.f32Min, .f32Max] {
                let module = `Shader.Compiler Tests`.kernel(locals: Self.locals, [.localGet(4), .localGet(5), .numeric(numeric), .drop])
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_f32") == "fn shader_f32(bits: u32) -> f32 {\n    return bitcast<f32>(bits);")
            }
        }

        @Test
        func `What WGSL has no instruction for is a function in the text, after those it calls`() throws {
            let pairs: [W3C.WebAssembly.Instruction.Numeric] = [.i64Add, .i64Mul, .i64Shl, .i64ShrS, .i64ShrU]
            var body = pairs.flatMap { [Instruction.localGet(2), .localGet(3), .numeric($0), .localSet(2)] }
            body += [
                .localGet(2), .localGet(3), .numeric(.i64LtS), .drop, .localGet(2), .localGet(3), .numeric(.i64LtU), .drop, .localGet(2), .numeric(.i64Clz), .drop, .localGet(2), .numeric(.i64Ctz),
                .drop,
            ]
            body += [.localGet(2), .numeric(.f32ConvertI64S), .numeric(.i64TruncF32S), .localSet(2), .localGet(0), .numeric(.i64ExtendI32S), .drop, .i32(1), .numeric(.i32Eqz), .drop]
            body += [.localGet(4), .localGet(5), .numeric(.f32Min), .localGet(5), .numeric(.f32Max), .drop, .f32(0), .numeric(.f32Sqrt), .call(0), .drop]
            let module = `Shader.Compiler Tests`.kernel(importing: [("env", "roundf", .init(parameters: [.f32], results: [.f32]))], locals: Self.locals, body)
            let text = try Shader.Compiler.wgsl(module)["k"]?.text ?? ""
            let helpers = text.split(separator: "\n", omittingEmptySubsequences: false).drop { !$0.hasPrefix("fn ") }.prefix { !$0.hasPrefix("fn shader_1(") }.joined(separator: "\n")
            #expect(
                helpers == """
                    fn shader_i64_sub(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {
                        return vec2<u32>(a.x - b.x, (a.y - b.y) - select(0u, 1u, a.x < b.x));
                    }

                    fn shader_f32_convert_i64_u(a: vec2<u32>) -> f32 {
                        return (f32(a.y) * 0x1.0p32f) + f32(a.x);
                    }

                    fn shader_i64_trunc_f32_u(a: f32) -> vec2<u32> {
                        if (!(a > 0.0f)) {
                            return vec2<u32>(0u, 0u);
                        }
                        if (a >= 0x1.0p64f) {
                            return vec2<u32>(4294967295u, 4294967295u);
                        }
                        let whole = trunc(a);
                        let top = floor(whole * 0x1.0p-32f);
                        return vec2<u32>(u32(whole - (top * 0x1.0p32f)), u32(top));
                    }

                    fn shader_f32(bits: u32) -> f32 {
                        return bitcast<f32>(bits);
                    }

                    fn shader_f32_convert_i64_s(a: vec2<u32>) -> f32 {
                        if (bitcast<i32>(a.y) < 0i) {
                            return -shader_f32_convert_i64_u(shader_i64_sub(vec2<u32>(0u, 0u), a));
                        }
                        return shader_f32_convert_i64_u(a);
                    }

                    fn shader_i64_add(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {
                        let low = a.x + b.x;
                        return vec2<u32>(low, (a.y + b.y) + select(0u, 1u, low < a.x));
                    }

                    fn shader_i64_clz(a: vec2<u32>) -> vec2<u32> {
                        if (a.y != 0u) {
                            return vec2<u32>(countLeadingZeros(a.y), 0u);
                        }
                        return vec2<u32>(32u + countLeadingZeros(a.x), 0u);
                    }

                    fn shader_i64_ctz(a: vec2<u32>) -> vec2<u32> {
                        if (a.x != 0u) {
                            return vec2<u32>(countTrailingZeros(a.x), 0u);
                        }
                        return vec2<u32>(32u + countTrailingZeros(a.y), 0u);
                    }

                    fn shader_i64_extend_s(a: i32) -> vec2<u32> {
                        return vec2<u32>(bitcast<u32>(a), bitcast<u32>(a >> 31u));
                    }

                    fn shader_i64_lt_s(a: vec2<u32>, b: vec2<u32>) -> bool {
                        return (bitcast<i32>(a.y) < bitcast<i32>(b.y)) || ((bitcast<i32>(a.y) == bitcast<i32>(b.y)) && (a.x < b.x));
                    }

                    fn shader_i64_lt_u(a: vec2<u32>, b: vec2<u32>) -> bool {
                        return (a.y < b.y) || ((a.y == b.y) && (a.x < b.x));
                    }

                    fn shader_i64_mul(a: vec2<u32>, b: vec2<u32>) -> vec2<u32> {
                        let p00 = (a.x & 65535u) * (b.x & 65535u);
                        let p01 = (a.x & 65535u) * (b.x >> 16u);
                        let p10 = (a.x >> 16u) * (b.x & 65535u);
                        let p11 = (a.x >> 16u) * (b.x >> 16u);
                        let middle = ((p00 >> 16u) + (p01 & 65535u)) + (p10 & 65535u);
                        return vec2<u32>((p00 & 65535u) | (middle << 16u), (((p11 + (p01 >> 16u)) + (p10 >> 16u)) + (middle >> 16u)) + ((a.x * b.y) + (a.y * b.x)));
                    }

                    fn shader_i64_shl(a: vec2<u32>, count: u32) -> vec2<u32> {
                        let s = count & 63u;
                        if (s == 0u) {
                            return a;
                        }
                        if (s < 32u) {
                            return vec2<u32>(a.x << s, (a.y << s) | (a.x >> (32u - s)));
                        }
                        return vec2<u32>(0u, a.x << (s - 32u));
                    }

                    fn shader_i64_shr_s(a: vec2<u32>, count: u32) -> vec2<u32> {
                        let s = count & 63u;
                        if (s == 0u) {
                            return a;
                        }
                        if (s < 32u) {
                            return vec2<u32>((a.x >> s) | (a.y << (32u - s)), bitcast<u32>(bitcast<i32>(a.y) >> s));
                        }
                        return vec2<u32>(bitcast<u32>(bitcast<i32>(a.y) >> (s - 32u)), bitcast<u32>(bitcast<i32>(a.y) >> 31u));
                    }

                    fn shader_i64_shr_u(a: vec2<u32>, count: u32) -> vec2<u32> {
                        let s = count & 63u;
                        if (s == 0u) {
                            return a;
                        }
                        if (s < 32u) {
                            return vec2<u32>((a.x >> s) | (a.y << (32u - s)), a.y >> s);
                        }
                        return vec2<u32>(a.y >> (s - 32u), 0u);
                    }

                    fn shader_i64_trunc_f32_s(a: f32) -> vec2<u32> {
                        if (a >= 0x1.0p63f) {
                            return vec2<u32>(4294967295u, 2147483647u);
                        }
                        if (a < -0x1.0p63f) {
                            return vec2<u32>(0u, 2147483648u);
                        }
                        if (a < 0.0f) {
                            return shader_i64_sub(vec2<u32>(0u, 0u), shader_i64_trunc_f32_u(abs(a)));
                        }
                        return shader_i64_trunc_f32_u(abs(a));
                    }

                    fn shader_keep(a: i32) -> i32 {
                        return a;
                    }

                    fn shader_keep_f32(a: f32) -> f32 {
                        return a;
                    }

                    fn shader_max(a: f32, b: f32) -> f32 {
                        if (((bitcast<u32>(a) & 2147483647u) > 2139095040u) || ((bitcast<u32>(b) & 2147483647u) > 2139095040u)) {
                            return shader_f32(2143289344u);
                        }
                        if (a == b) {
                            return bitcast<f32>(bitcast<u32>(a) & bitcast<u32>(b));
                        }
                        return select(b, a, a > b);
                    }

                    fn shader_min(a: f32, b: f32) -> f32 {
                        if (((bitcast<u32>(a) & 2147483647u) > 2139095040u) || ((bitcast<u32>(b) & 2147483647u) > 2139095040u)) {
                            return shader_f32(2143289344u);
                        }
                        if (a == b) {
                            return bitcast<f32>(bitcast<u32>(a) | bitcast<u32>(b));
                        }
                        return select(b, a, a < b);
                    }

                    fn shader_round(a: f32) -> f32 {
                        let whole = trunc(a);
                        return select(whole, whole + sign(a), abs(a - whole) >= 0x1.0p-1f);
                    }

                    """
            )
        }

        @Test
        func `Two 32-bit constants are worked out before the text, unless WebAssembly stops there`() throws {
            let rows: [(numeric: W3C.WebAssembly.Instruction.Numeric, first: Int32, second: Int32, whole: Int32)] = [
                (.i32Add, .max, 1, .min), (.i32Sub, .min, 1, .max), (.i32Mul, 65536, 65537, 65536), (.i32DivS, -7, 2, -3), (.i32RemS, -7, 2, -1), (.i32RemS, .min, -1, 0),
                (.i32DivU, -2, 2, .max), (.i32RemU, -1, 10, 5), (.i32And, 12, 10, 8), (.i32Or, 12, 10, 14), (.i32Xor, 12, 10, 6), (.i32Shl, 1, 33, 2), (.i32ShrS, -8, 1, -4),
                (.i32ShrU, -8, 1, 2_147_483_644), (.i32Rotl, .min, 1, 1), (.i32Rotl, 5, 32, 5), (.i32Rotr, 1, 1, .min), (.i32Rotr, 5, 0, 5),
            ]
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel([.i32(row.first), .i32(row.second), .numeric(row.numeric), .localSet(0)])
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    l0 = \(W3C.WGSL.Expression.i32(row.whole));"), "\(row)")
            }
        }

        @Test
        func `The rest of a signed division of two constants is the language's own, at every edge`() throws {
            let edges: [Int32] = [0, 1, -1, 2, -7, 1_640_531_527, .max - 1, .max, .min + 1, .min]
            for first in edges {
                for second in edges where second != 0 {
                    let whole = second == -1 ? 0 : first % second
                    let module = `Shader.Compiler Tests`.kernel([.i32(first), .i32(second), .numeric(.i32RemS), .localSet(0)])
                    #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    l0 = \(W3C.WGSL.Expression.i32(whole));"), "\(first) % \(second)")
                }
            }
        }

        @Test
        func `A division WebAssembly stops at is not worked out by the shader's compiler, which would refuse it`() throws {
            let rows: [(numeric: W3C.WebAssembly.Instruction.Numeric, first: Instruction, second: Int32, text: String)] = [
                (.i32DivS, .i32(1), 0, "1i / shader_keep(0i)"), (.i32DivS, .i32(.min), -1, "(i32(-2147483648)) / shader_keep(-1i)"), (.i32RemS, .i32(1), 0, "1i % shader_keep(0i)"),
                (.i32DivU, .i32(1), 0, "bitcast<i32>(1u / bitcast<u32>(shader_keep(0i)))"), (.i32RemU, .i32(1), 0, "bitcast<i32>(1u % bitcast<u32>(shader_keep(0i)))"),
                (.i32RemU, .localGet(0), 0, "bitcast<i32>(bitcast<u32>(l0) % bitcast<u32>(shader_keep(0i)))"),
                (.i32DivS, .localGet(0), 3, "l0 / 3i"),
            ]
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel([row.first, .i32(row.second), .numeric(row.numeric), .drop])
                let text = try `Shader.Compiler Tests`.wgsl(module, "shader_0")
                #expect(text.hasSuffix("    let t1 = \(row.text);"), "\(text)")
            }
        }

        @Test
        func `Two 64-bit constants are worked out before the text`() throws {
            let rows: [(numeric: W3C.WebAssembly.Instruction.Numeric, first: Int64, second: Int64, low: UInt32, high: UInt32)] = [
                (.i64Add, 0xFFFF_FFFF, 1, 0, 1), (.i64Sub, 0, 1, .max, .max), (.i64Mul, 0x1_0000_0001, 3, 3, 3), (.i64And, -1, 5, 5, 0), (.i64Or, 1, 0x2_0000_0000, 1, 2), (.i64Xor, -1, 0, .max, .max),
                (.i64Shl, 1, 97, 0, 2), (.i64ShrU, -1, 60, 15, 0), (.i64ShrS, .min, 63, .max, .max), (.i64Rotl, .min, 1, 1, 0), (.i64Rotl, 5, 0, 5, 0), (.i64Rotr, 1, 1, 0, 0x8000_0000),
                (.i64Rotr, 5, 64, 5, 0),
            ]
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel(locals: Self.locals, [.i64(row.first), .i64(row.second), .numeric(row.numeric), .localSet(2)])
                #expect(try `Shader.Compiler Tests`.wgsl(module, "shader_0").hasSuffix("    l2 = vec2<u32>(\(row.low)u, \(row.high)u);"), "\(row)")
            }
        }

        @Test
        func `The smaller and the larger float in Metal are functions of their own, with a NaN and a signed zero as WebAssembly has them`() throws {
            func pair(_ numeric: W3C.WebAssembly.Instruction.Numeric) -> Module {
                `Shader.Compiler Tests`.kernel(locals: [.f32, .f32], [.localGet(2), .localGet(3), .numeric(numeric), .drop])
            }
            #expect(
                try Shader.Compiler.metal(pair(.f32Min)).text == """
                    struct Shader_State {
                    };

                    static inline float shader_min(float first, float second) {
                        if (isnan(first) || isnan(second)) {
                            return as_type<float>(2143289344u);
                        }
                        if (first == second) {
                            return as_type<float>(as_type<uint>(first) | as_type<uint>(second));
                        }
                        return (first < second) ? first : second;
                    }

                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        float l2 = as_type<float>(0u);
                        float l3 = as_type<float>(0u);
                        float t1 = shader_min(l2, l3);
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]]) {
                        Shader_State s;
                        shader_0(s, int(id.x), int(id.y));
                    }

                    """
            )
            #expect(
                try Shader.Compiler.metal(pair(.f32Max)).text == """
                    struct Shader_State {
                    };

                    static inline float shader_max(float first, float second) {
                        if (isnan(first) || isnan(second)) {
                            return as_type<float>(2143289344u);
                        }
                        if (first == second) {
                            return as_type<float>(as_type<uint>(first) & as_type<uint>(second));
                        }
                        return (first > second) ? first : second;
                    }

                    static __attribute__((always_inline)) void shader_0(thread Shader_State & s, int l0, int l1) {
                        float l2 = as_type<float>(0u);
                        float l3 = as_type<float>(0u);
                        float t1 = shader_max(l2, l3);
                    }

                    kernel void k(uint2 id [[thread_position_in_grid]]) {
                        Shader_State s;
                        shader_0(s, int(id.x), int(id.y));
                    }

                    """
            )
        }

        @Test
        func `Two 32-bit constants are worked out before the text in Metal too, where no order of bits or sign matters`() throws {
            let rows: [(numeric: W3C.WebAssembly.Instruction.Numeric, whole: UInt32)] = [
                (.i32Add, 4), (.i32Sub, 4_294_967_288), (.i32Mul, 4_294_967_284), (.i32And, 6), (.i32Or, 4_294_967_294),
            ]
            for row in rows {
                let module = `Shader.Compiler Tests`.kernel([.i32(-2), .i32(6), .numeric(row.numeric), .localSet(0)])
                #expect(try `Shader.Compiler Tests`.metal(module, "shader_0").hasSuffix("    l0 = int(\(row.whole)u);"), "\(row)")
            }
        }
    }
}
