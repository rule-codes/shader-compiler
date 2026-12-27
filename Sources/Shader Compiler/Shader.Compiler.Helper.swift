internal import Apple_Metal_Shading_Language
internal import Shader

extension Shader.Compiler {
    enum Helper: String, CaseIterable, Comparable {
        case load = "shader_load"
        case loadStack = "shader_load_stack"
        case storeStack = "shader_store_stack"
        case loadByte = "shader_load_byte"
        case store = "shader_store"
        case storeByte = "shader_store_byte"
        case least = "shader_min"
        case most = "shader_max"
    }
}

extension Shader.Compiler.Helper {
    static func < (first: Self, second: Self) -> Bool { first.rawValue < second.rawValue }

    static let loading: Set<Self> = [.load, .loadByte, .storeByte]

    static func needed(by wanted: Set<Self>) -> [Self] {
        var all = wanted
        if all.contains(.loadByte) || all.contains(.storeByte) { all.insert(.load) }
        if all.contains(.storeByte) { all.insert(.store) }
        return allCases.filter(all.contains).sorted()
    }

    func function(_ memory: Shader.Compiler.Memory) -> Apple.MetalShadingLanguage.Function {
        let state = Apple.MetalShadingLanguage.Function.Parameter(Shader.Compiler.Unit.stateKind, "s")
        let address = Apple.MetalShadingLanguage.Function.Parameter(.uint, "at")
        let at = Apple.MetalShadingLanguage.Expression.name("at")
        let value = Apple.MetalShadingLanguage.Expression.name("value")
        let s = Shader.Compiler.Unit.state
        func inner(
            _ result: Apple.MetalShadingLanguage.Kind,
            _ parameters: [Apple.MetalShadingLanguage.Function.Parameter],
            _ body: [Apple.MetalShadingLanguage.Statement]
        ) -> Apple.MetalShadingLanguage.Function {
            .init(role: .inline, result: result, name: rawValue, parameters: parameters, body: body)
        }
        func place(_ start: Int32) -> Apple.MetalShadingLanguage.Expression {
            .binary(.binary(at, .minus, .uint(UInt32(bitPattern: start))), .right, .uint(2))
        }
        let stack = Apple.MetalShadingLanguage.Expression.element(.member(s, "memory"), place(memory.bottom))
        let inside = Apple.MetalShadingLanguage.Expression.binary(.binary(at, .minus, .uint(UInt32(bitPattern: memory.bottom))), .less, .uint(memory.size))
        let shift = Apple.MetalShadingLanguage.Expression.binary(.binary(at, .and, .uint(3)), .left, .uint(3))
        let word = Apple.MetalShadingLanguage.Expression.binary(at, .and, .uint(~3))
        switch self {
        case .loadStack: return inner(.uint, [state, address], [.return(stack)])
        case .storeStack: return inner(.void, [state, address, .init(.uint, "value")], [.assign(stack, value)])

        case .load:
            var body: [Apple.MetalShadingLanguage.Statement] = []
            if memory.size > 0 { body.append(.if(inside, [.return(stack)])) }
            if memory.image.words.isEmpty {
                body.append(.return(.uint(0)))
            } else {
                let inImage = Apple.MetalShadingLanguage.Expression.binary(place(memory.image.start), .less, .uint(UInt32(clamping: memory.image.words.count)))
                body.append(.return(.conditional(inImage, .element(.name(Shader.Compiler.Image.name), place(memory.image.start)), .uint(0))))
            }
            return inner(.uint, [state, address], body)

        case .loadByte:
            let loaded = Apple.MetalShadingLanguage.Expression.call(Self.load.rawValue, [s, word])
            return inner(.uint, [state, address], [.return(.binary(.binary(loaded, .right, shift), .and, .uint(255)))])

        case .store:
            let body: [Apple.MetalShadingLanguage.Statement] = memory.size > 0 ? [.if(inside, [.assign(stack, value)])] : []
            return inner(.void, [state, address, .init(.uint, "value")], body)

        case .storeByte:
            let loaded = Apple.MetalShadingLanguage.Expression.call(Self.load.rawValue, [s, word])
            let cleared = Apple.MetalShadingLanguage.Expression.binary(loaded, .and, .unary(.complement, .binary(.uint(255), .left, shift)))
            let put = Apple.MetalShadingLanguage.Expression.binary(cleared, .or, .binary(.binary(value, .and, .uint(255)), .left, shift))
            return inner(.void, [state, address, .init(.uint, "value")], [.evaluate(.call(Self.store.rawValue, [s, word, put]))])

        case .least, .most:
            let first = Apple.MetalShadingLanguage.Expression.name("first")
            let second = Apple.MetalShadingLanguage.Expression.name("second")
            let nan = Apple.MetalShadingLanguage.Expression.binary(.call("isnan", [first]), .either, .call("isnan", [second]))
            let same = Apple.MetalShadingLanguage.Expression.binary(first, .equal, second)
            let bits = Apple.MetalShadingLanguage.Expression.bits(
                .float,
                .binary(.bits(.uint, first), self == .least ? .or : .and, .bits(.uint, second))
            )
            let chosen = Apple.MetalShadingLanguage.Expression.conditional(.binary(first, self == .least ? .less : .greater, second), first, second)
            return inner(
                .float,
                [.init(.float, "first"), .init(.float, "second")],
                [.if(nan, [.return(.float(0x7FC0_0000))]), .if(same, [.return(bits)]), .return(chosen)]
            )
        }
    }
}
