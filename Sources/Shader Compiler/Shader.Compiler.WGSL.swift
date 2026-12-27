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
    static let buffers: UInt32 = 32
    static let textures: UInt32 = 8
    static func texture(_ number: Int32) -> String { "shader_texture\(number)" }
    static let sampler = "shader_sampler"
    static let texel = "shader_texel"
    static let position = "shader_position"
    static let color = "shader_color"
    static func handed(_ place: Int32, flat: Bool) -> String { flat ? "shader_f\(place)" : "shader_v\(place)" }

    static func base(_ number: Int32) -> W3C.WGSL.Expression {
        let place = UInt32(bitPattern: number)
        let lane =
            switch place % 4 {
            case 0: "x"
            case 1: "y"
            case 2: "z"
            default: "w"
            }
        return .member(.element(.member(.name(dispatch), "bases"), .u32(place / 4)), lane)
    }

    static func unsigned(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        if case .i32(let number) = expression { .u32(UInt32(bitPattern: number)) } else { .bitcast(.u32, expression) }
    }

    static func signed(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression { .bitcast(.i32, expression) }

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
