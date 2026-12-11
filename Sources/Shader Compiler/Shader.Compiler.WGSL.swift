internal import Shader
internal import W3C_WGSL

extension Shader.Compiler {
    enum WGSL {}
}

extension Shader.Compiler.WGSL {

    static let wide = W3C.WGSL.Kind.vector(.u32, 2)

    static let heap = "heap"
    static let image = "image"
    static let surface = "surface"
    static let dispatch = "dispatch"
    static let buffers = 32
    static let textures = 8
    static func texture(_ number: Int32) -> String { "shader_texture\(number)" }
    static let sampler = "shader_sampler"
    static let texel = "shader_texel"
    static let position = "shader_position"
    static let color = "shader_color"
    static func handed(_ place: Int32, flat: Bool) -> String { flat ? "shader_f\(place)" : "shader_v\(place)" }

    static func base(_ number: Int32) -> W3C.WGSL.Expression {
        let lanes = ["x", "y", "z", "w"]
        let vector = W3C.WGSL.Expression.element(.member(.name(dispatch), "bases"), .u32(UInt32(number) / 4))
        return .member(vector, lanes[Int(number) % 4])
    }

    static func unsigned(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        switch expression {
        case .i32(let number): .u32(UInt32(bitPattern: number))
        case .bitcast(.i32, let inner): inner
        default: .bitcast(.u32, expression)
        }
    }

    static func signed(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        switch expression {
        case .u32(let number): .i32(Int32(bitPattern: number))
        case .bitcast(.u32, let inner): inner
        default: .bitcast(.i32, expression)
        }
    }

    static func truth(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression { .binary(expression, .unequal, .i32(0)) }

    static func number(_ condition: W3C.WGSL.Expression) -> W3C.WGSL.Expression { .construct(.i32, [condition]) }

    static func wide(_ number: UInt64) -> W3C.WGSL.Expression {
        .construct(wide, [.u32(UInt32(truncatingIfNeeded: number)), .u32(UInt32(truncatingIfNeeded: number >> 32))])
    }

    static func wideNumber(_ expression: W3C.WGSL.Expression) -> UInt64? {
        guard case .construct(wide, let parts) = expression, parts.count == 2, case .u32(let low) = parts[0], case .u32(let high) = parts[1]
        else { return nil }
        return UInt64(high) << 32 | UInt64(low)
    }

    static func float(_ bits: UInt32, _ helpers: inout Set<Helper>) -> W3C.WGSL.Expression {
        guard (bits >> 23) & 0xFF == 0xFF else { return .f32(bits) }
        helpers.insert(.float)
        return .call(Helper.float.rawValue, [.u32(bits)])
    }
}
