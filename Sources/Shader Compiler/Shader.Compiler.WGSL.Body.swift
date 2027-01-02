internal import Shader
internal import W3C_WGSL
internal import W3C_WebAssembly

extension Shader.Compiler.WGSL {
    struct Body {

        let module: W3C.WebAssembly.Module
        let key: Shader.Compiler.Key
        let surveyed: [Int: Shader.Compiler.Use]
        let numbering: [Int: [Int: Shader.Compiler.Access]]
        let unread: [Int: Set<Int>]
        var locals: [W3C.WebAssembly.Value] = []
        var results: [W3C.WebAssembly.Value] = []
        var stack: [Entry] = []
        var base = 0
        var frames: [Frame] = []
        var made = 0
        var blocks: UInt32 = 0
        var branches = false
        var helpers: Set<Shader.Compiler.WGSL.Helper> = []
        var arrays: [Int32: Int32] = [:]
        var surface = false
        var fixed: [Int: Int32] = [:]
        var entry = false
        var atomic = false
        var bytes = false
        var stage: String?
        var stacked: Set<String> = []

        init(
            module: W3C.WebAssembly.Module,
            key: Shader.Compiler.Key,
            numbering: [Int: [Int: Shader.Compiler.Access]],
            unread: [Int: Set<Int>],
            surveyed: [Int: Shader.Compiler.Use]
        ) {
            self.module = module
            self.key = key
            self.surveyed = surveyed
            self.numbering = numbering
            self.unread = unread
        }
    }
}

extension Shader.Compiler.WGSL.Body {
    var index: Int { key.index }

    static let target = W3C.WGSL.Expression.name("shader_target")

    mutating func function() throws(Shader.Compiler.Error) -> W3C.WGSL.Function {
        guard let function = module.function(at: index), let signature = module.signature(at: index), signature.results.count < 2 else {
            throw .malformed(function: index)
        }
        locals = signature.parameters + function.locals
        results = signature.results
        var parameters: [W3C.WGSL.Function.Parameter] = []
        parameters.reserveCapacity(locals.count)
        var head: [W3C.WGSL.Statement] = []
        head.reserveCapacity(locals.count + 1)
        for (number, value) in locals.enumerated() {
            let kind = try kind(value)
            if numbering[index]?[number] != nil {
                parameters.append(.init(.u32, "l\(number)"))
            } else if number < signature.parameters.count {
                parameters.append(.init(kind, "p\(number)"))
                head.append(.var(kind, "l\(number)", .name("p\(number)")))
            } else {
                head.append(.var(kind, "l\(number)", Self.zero(value)))
            }
        }
        var body: [W3C.WGSL.Statement] = []
        let ended = try write(function.body, into: &body)
        if !ended, let result = results.first {
            body.append(.return(try pop(result)))
        }
        if branches { head.append(.var(.u32, "shader_target", .u32(0))) }
        return .init(
            result: try results.first.map { value throws(Shader.Compiler.Error) in try kind(value) },
            name: key.name,
            parameters: parameters,
            body: head + body
        )
    }

    func kind(_ value: W3C.WebAssembly.Value) throws(Shader.Compiler.Error) -> W3C.WGSL.Kind {
        switch value {
        case .i32: .i32
        case .i64: Shader.Compiler.WGSL.wide
        case .f32: .f32
        default: throw .value(value, function: index)
        }
    }

    static func zero(_ value: W3C.WebAssembly.Value) -> W3C.WGSL.Expression {
        switch value {
        case .i64: Shader.Compiler.WGSL.wide(0)
        case .f32: .f32(0)
        default: .i32(0)
        }
    }
}

extension Shader.Compiler.WGSL.Body {
    mutating func pop(_ value: W3C.WebAssembly.Value? = nil) throws(Shader.Compiler.Error) -> W3C.WGSL.Expression {
        guard stack.count > base, let entry = stack.popLast(), value == nil || entry.value == value else { throw .malformed(function: index) }
        return entry.expression
    }

    var top: Entry? { stack.count > base ? stack.last : nil }

    mutating func clear() {
        while stack.count > base { stack.removeLast() }
    }

    mutating func forget(_ locals: Set<Int>) {
        for local in locals {
            fixed[local] = nil
            stacked.remove("l\(local)")
        }
    }

    func stacked(_ expression: W3C.WGSL.Expression) -> Bool {
        if case .name(let name) = expression { stacked.contains(name) } else { false }
    }

    mutating func push(_ value: W3C.WebAssembly.Value, _ expression: W3C.WGSL.Expression) {
        stack.append(.init(value: value, expression: expression))
    }

    mutating func make(_ value: W3C.WebAssembly.Value, _ expression: W3C.WGSL.Expression, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        made += 1
        out.append(.let("t\(made)", expression))
        push(value, .name("t\(made)"))
    }

    mutating func keep(local: Int? = nil, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        for place in stack.indices {
            guard case .name(let name) = stack[place].expression, name.hasPrefix("l"), local.map({ name == "l\($0)" }) ?? true else { continue }
            made += 1
            out.append(.let("t\(made)", stack[place].expression))
            if stacked(stack[place].expression) { stacked.insert("t\(made)") }
            stack[place].expression = .name("t\(made)")
        }
    }

    mutating func write(_ instructions: [W3C.WebAssembly.Instruction], into out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) -> Bool {
        for instruction in instructions where try step(instruction, &out) { return true }
        return false
    }

    private mutating func step(_ instruction: W3C.WebAssembly.Instruction, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) -> Bool {
        switch instruction {
        case .block(let block, let body): return try open(block, body, &out) { unit, out throws(Shader.Compiler.Error) in try unit.write(body, into: &out) }
        case .loop(let block, let body): return try open(block, body, loop: true, &out) { unit, out throws(Shader.Compiler.Error) in try unit.write(body, into: &out) }

        case .if(let block, let then, let otherwise):
            let condition = Shader.Compiler.WGSL.truth(try pop(.i32))
            return try open(block, then + otherwise, &out) { unit, out throws(Shader.Compiler.Error) in
                try unit.choose(condition, then: then, otherwise: otherwise, &out)
            }

        case .br(let label):
            try branch(label, &out)
            return true

        case .brIf(let label):
            let condition = try pop(.i32)
            var taken: [W3C.WGSL.Statement] = []
            try branch(label, &taken)
            out.append(.if(Shader.Compiler.WGSL.truth(condition), taken))
            return false

        case .brTable(let labels, let otherwise):
            let chosen = try pop(.i32)
            var number: UInt32 = 0
            for label in labels {
                var taken: [W3C.WGSL.Statement] = []
                try branch(label, &taken)
                out.append(.if(.binary(chosen, .equal, .i32(Int32(bitPattern: number))), taken))
                number &+= 1
            }
            try branch(otherwise, &out)
            return true

        case .return:
            try branch(frames.count, &out)
            return true

        case .unreachable:
            out.append(.return(results.first.map(Self.zero)))
            return true

        default:
            try plain(instruction, &out)
            return false
        }
    }

    private mutating func choose(
        _ condition: W3C.WGSL.Expression,
        then: [W3C.WebAssembly.Instruction],
        otherwise: [W3C.WebAssembly.Instruction],
        _ out: inout [W3C.WGSL.Statement]
    ) throws(Shader.Compiler.Error) -> Bool {
        let known = (fixed, stacked)
        var first: [W3C.WGSL.Statement] = []
        let firstEnds = try write(then, into: &first)
        if !firstEnds { try give(&first) }
        clear()
        (fixed, stacked) = known
        var second: [W3C.WGSL.Statement] = []
        let secondEnds = try write(otherwise, into: &second)
        if !secondEnds { try give(&second) }
        out.append(.if(condition, first, else: second))
        return true
    }

    private mutating func give(_ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        guard let result = frames.last?.result else { return }
        out.append(.assign(.name(result.name), try pop(result.value)))
    }

    private mutating func open(
        _ block: W3C.WebAssembly.Instruction.Block,
        _ inside: [W3C.WebAssembly.Instruction],
        loop: Bool = false,
        _ out: inout [W3C.WGSL.Statement],
        _ body: (inout Self, inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) -> Bool
    ) throws(Shader.Compiler.Error) -> Bool {
        try keep(&out)
        let changed = inside.assigned
        if loop { forget(changed) }
        var result: (value: W3C.WebAssembly.Value, name: String)?
        switch block {
        case .empty: break

        case .result(let value):
            made += 1
            result = (value, "t\(made)")
            out.append(.var(try kind(value), "t\(made)", Self.zero(value)))

        case .type(let type):
            guard (0..<module.types.count).contains(type), module.types[type].parameters.isEmpty, module.types[type].results.isEmpty else {
                throw .block(function: index)
            }
        }
        blocks += 1
        let id = blocks
        frames.append(.init(loop: loop, id: id, result: result))
        let outer = base
        base = stack.count
        var inner: [W3C.WGSL.Statement] = []
        let ended = try body(&self, &inner)
        if !ended { try give(&inner) }
        clear()
        base = outer
        let named = frames.popLast()?.named == true
        if !loop || !ended { inner.append(.break) }
        out.append(.loop(inner))
        if named, !loop {
            out.append(.if(.binary(Self.target, .equal, .u32(id)), [.assign(Self.target, .u32(0))]))
        }
        if let around = frames.last, frames.contains(where: { $0.named }) {
            let goes: [W3C.WGSL.Statement] =
                around.loop && around.named
                ? [.if(.binary(Self.target, .equal, .u32(around.id)), [.assign(Self.target, .u32(0)), .continue]), .break]
                : [.break]
            out.append(.if(.binary(Self.target, .unequal, .u32(0)), goes))
        }
        forget(changed)
        if let result { push(result.value, .name(result.name)) }
        return false
    }

    private mutating func branch(_ label: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        guard label >= 0 else { throw .malformed(function: index) }
        if label == frames.count {
            guard let result = results.first else {
                out.append(.return(nil))
                return
            }
            guard let entry = top, entry.value == result else { throw .malformed(function: index) }
            out.append(.return(entry.expression))
            return
        }
        let place = frames.endIndex - 1 - label
        guard (0..<frames.count).contains(place) else { throw .malformed(function: index) }
        if !frames[place].loop, let result = frames[place].result {
            guard let entry = top, entry.value == result.value else { throw .malformed(function: index) }
            out.append(.assign(.name(result.name), entry.expression))
        }
        if label > 0 {
            frames[place].named = true
            branches = true
            out.append(.assign(Self.target, .u32(frames[place].id)))
        }
        out.append(label == 0 && frames[place].loop ? .continue : .break)
    }
}

extension Shader.Compiler.WGSL.Body {
    mutating func plain(_ instruction: W3C.WebAssembly.Instruction, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        switch instruction {
        case .nop: break
        case .drop: _ = try pop()

        case .select, .selectOf:
            let condition = try pop(.i32)
            let second = try pop()
            guard let value = top?.value else { throw .malformed(function: index) }
            let first = try pop()
            let address = stacked(first) && stacked(second)
            defer { if address { stacked.insert("t\(made)") } }
            try make(value, .call("select", [second, first, Shader.Compiler.WGSL.truth(condition)]), &out)

        case .localGet(let number):
            guard (0..<locals.count).contains(number) else { throw .malformed(function: index) }
            if let fixed = fixed[number] {
                push(.i32, .i32(fixed))
            } else {
                push(locals[number], .name("l\(number)"))
            }

        case .localSet(let number): try set(number, try pop(), &out)

        case .localTee(let number):
            guard let entry = top else { throw .malformed(function: index) }
            _ = try pop()
            try set(number, entry.expression, &out)
            if let whole = fixed[number] {
                push(.i32, .i32(whole))
            } else {
                push(entry.value, .name("l\(number)"))
            }

        case .globalGet(let number):
            guard (0..<module.globals.count).contains(number) else { throw .malformed(function: index) }
            try make(module.globals[number].kind.value, .name("shader_g\(number)"), &out)
            if number == 0 { stacked.insert("t\(made)") }

        case .globalSet(let number): out.append(.assign(.name("shader_g\(number)"), try pop()))
        case .i32(let number): push(.i32, .i32(number))
        case .i64(let number): push(.i64, Shader.Compiler.WGSL.wide(UInt64(bitPattern: number)))
        case .f32(let bits): push(.f32, Shader.Compiler.WGSL.float(bits, &helpers))
        case .f64: throw .value(.f64, function: index)
        case .load(let load, let address) where address.memory == 0: try self.load(load, address, &out)
        case .store(let store, let address) where address.memory == 0: try self.store(store, address, &out)
        case .memoryCopy(to: 0, from: 0): try fill(&out, copying: true)
        case .memoryFill(0): try fill(&out, copying: false)
        case .numeric(let numeric): try self.numeric(numeric, &out)

        case .saturating(let saturating):
            let value = try pop(.f32)
            switch saturating {
            case .i32TruncSatF32S: try make(.i32, .construct(.i32, [value]), &out)
            case .i32TruncSatF32U: try make(.i32, Shader.Compiler.WGSL.signed(.construct(.u32, [value])), &out)
            case .i64TruncSatF32S: try make(.i64, call(.truncate, [value]), &out)
            case .i64TruncSatF32U: try make(.i64, call(.truncateUnsigned, [value]), &out)
            default: throw .value(.f64, function: index)
            }

        case .call(let callee): try call(callee, &out)
        default: throw .instruction("\(instruction)", function: index)
        }
    }

    mutating func call(_ helper: Shader.Compiler.WGSL.Helper, _ arguments: [W3C.WGSL.Expression]) -> W3C.WGSL.Expression {
        helpers.insert(helper)
        return .call(helper.rawValue, arguments)
    }

    private mutating func set(_ number: Int, _ value: W3C.WGSL.Expression, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        guard (0..<locals.count).contains(number) else { throw .malformed(function: index) }
        fixed[number] = locals[number] == .i32 ? Self.number(value) : nil
        let address = stacked(value)
        try keep(local: number, &out)
        if address { stacked.insert("l\(number)") } else { stacked.remove("l\(number)") }
        if value != .name("l\(number)") { out.append(.assign(.name("l\(number)"), value)) }
    }

    private mutating func arguments(_ count: Int) throws(Shader.Compiler.Error) -> [W3C.WGSL.Expression] {
        var given: [W3C.WGSL.Expression] = []
        given.reserveCapacity(count)
        while given.count < count { given.append(try pop()) }
        given.reverse()
        return given
    }

    private mutating func call(_ callee: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let imported = module.imported
        guard let signature = module.signature(at: callee) else { throw .malformed(function: index) }
        if (0..<imported.count).contains(callee) {
            try outside(imported[callee].module, imported[callee].name, signature.parameters.count, &out)
            return
        }
        let arguments = try arguments(signature.parameters.count)
        var called = Shader.Compiler.Key(index: callee)
        if let its = surveyed[callee] { called.constants = key.constants.intersection(its.fixed) }
        var given: [W3C.WGSL.Expression] = []
        given.reserveCapacity(arguments.count)
        for (place, argument) in arguments.enumerated() {
            if numbering[callee]?[place] != nil {
                given.append(try buffer(argument))
            } else if unread[callee]?.contains(place) == true {
                given.append(Self.zero(signature.parameters[place]))
            } else {
                given.append(argument)
            }
        }
        if let result = signature.results.first {
            try make(result, .call(called.name, given), &out)
        } else {
            out.append(.call(called.name, given))
        }
    }

    static func number(_ expression: W3C.WGSL.Expression?) -> Int32? {
        guard case .i32(let number)? = expression else { return nil }
        return number
    }

    private func constant(_ expression: W3C.WGSL.Expression) throws(Shader.Compiler.Error) -> Int32 {
        guard let number = Self.number(expression) else { throw .constant(function: index) }
        return number
    }

    private func buffer(_ expression: W3C.WGSL.Expression) throws(Shader.Compiler.Error) -> W3C.WGSL.Expression {
        if let number = Self.number(expression) {
            guard UInt32(bitPattern: number) < Shader.Compiler.WGSL.buffers else { throw .constant(function: index) }
            return Shader.Compiler.WGSL.base(number)
        }
        guard !entry, case .name(let name) = expression, name.hasPrefix("l"), let local = Int(name.dropFirst()),
            numbering[index]?[local] != nil
        else { throw .constant(function: index) }
        return .name(name)
    }

    private mutating func word(_ memory: W3C.WGSL.Expression, _ offset: W3C.WGSL.Expression, plus: UInt32 = 0, _ out: inout [W3C.WGSL.Statement]) -> W3C.WGSL.Expression {
        let at: W3C.WGSL.Expression
        if let number = Self.number(offset) {
            at = .binary(memory, .plus, .u32(UInt32(bitPattern: number) >> 2 &+ plus))
        } else {
            let place = W3C.WGSL.Expression.binary(Shader.Compiler.WGSL.unsigned(offset), .right, .u32(2))
            at = .binary(memory, .plus, plus == 0 ? place : .binary(place, .plus, .u32(plus)))
        }
        return .element(.name(Shader.Compiler.WGSL.heap), at)
    }

    private func read(_ place: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        atomic ? .call("atomicLoad", [.unary(.address, place)]) : place
    }

    private func write(_ place: W3C.WGSL.Expression, _ value: W3C.WGSL.Expression) -> W3C.WGSL.Statement {
        atomic ? .call("atomicStore", [.unary(.address, place), value]) : .assign(place, value)
    }

    private func component(_ expression: W3C.WGSL.Expression) throws(Shader.Compiler.Error) -> W3C.WGSL.Expression {
        guard let number = Self.number(expression), (0..<4).contains(number) else { throw .constant(function: index) }
        return .u32(UInt32(number))
    }

    private func texture(_ expression: W3C.WGSL.Expression) throws(Shader.Compiler.Error) -> W3C.WGSL.Expression {
        let number = try constant(expression)
        guard UInt32(bitPattern: number) < Shader.Compiler.WGSL.textures else { throw .constant(function: index) }
        return .name(Shader.Compiler.WGSL.texture(number))
    }

    private static func shift(_ offset: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        .binary(.binary(Shader.Compiler.WGSL.unsigned(offset), .and, .u32(3)), .left, .u32(3))
    }

    private mutating func outside(_ from: String, _ name: String, _ count: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        if let stage, ["store", "store_wide", "store_byte", "surface", "texture_store"].contains(name), from == "shader" {
            throw .stage(entry: stage)
        }
        switch (from, name, count) {
        case ("shader", "texture_load", 3):
            let corner = try arguments(2)
            let texture = try texture(pop())
            let place = W3C.WGSL.Expression.construct(.vector(.u32, 2), corner.map(Shader.Compiler.WGSL.unsigned))
            out.append(.assign(.name(Shader.Compiler.WGSL.texel), .call("textureLoad", [texture, place, .i32(0)])))

        case ("shader", "texture_sample", 3):
            let place = try arguments(2)
            let texture = try texture(pop())
            let size = W3C.WGSL.Expression.construct(.vector(.f32, 2), [.call("textureDimensions", [texture])])
            let point = W3C.WGSL.Expression.binary(.construct(.vector(.f32, 2), place), .over, size)
            out.append(.assign(.name(Shader.Compiler.WGSL.texel), .call("textureSampleLevel", [texture, .name(Shader.Compiler.WGSL.sampler), point, .f32(0)])))

        case ("shader", "texel", 1):
            let lane = try component(pop())
            try make(.f32, .element(.name(Shader.Compiler.WGSL.texel), lane), &out)

        case ("shader", "texture_store", 7):
            let corner = try arguments(2)
            let color = try arguments(4)
            let texture = try texture(pop())
            let place = W3C.WGSL.Expression.construct(.vector(.u32, 2), corner.map(Shader.Compiler.WGSL.unsigned))
            out.append(.call("textureStore", [texture, place, .construct(.vector(.f32, 4), color)]))

        case ("shader", "position", 4):
            let value = try arguments(4)
            out.append(.assign(.name(Shader.Compiler.WGSL.position), .construct(.vector(.f32, 4), value)))

        case ("shader", "vary", 5):
            let value = try arguments(4)
            let place = try constant(pop())
            out.append(.assign(.name(Shader.Compiler.WGSL.handed(place, flat: false)), .construct(.vector(.f32, 4), value)))

        case ("shader", "vary_flat", 5):
            let value = try arguments(4)
            let place = try constant(pop())
            let vector = W3C.WGSL.Expression.construct(.vector(.u32, 4), value.map(Shader.Compiler.WGSL.unsigned))
            out.append(.assign(.name(Shader.Compiler.WGSL.handed(place, flat: true)), vector))

        case ("shader", "varying", 2):
            let lane = try component(pop())
            let place = try constant(pop())
            try make(.f32, .element(.name(Shader.Compiler.WGSL.handed(place, flat: false)), lane), &out)

        case ("shader", "varying_flat", 2):
            let lane = try component(pop())
            let place = try constant(pop())
            let whole = W3C.WGSL.Expression.element(.name(Shader.Compiler.WGSL.handed(place, flat: true)), lane)
            try make(.i32, Shader.Compiler.WGSL.signed(whole), &out)

        case ("shader", "result", 2):
            let value = try pop()
            let lane = try component(pop())
            out.append(.assign(.element(.name(Shader.Compiler.WGSL.color), lane), value))

        case ("shader", "load", 2):
            let offset = try pop()
            let memory = try buffer(pop())
            try make(.i32, Shader.Compiler.WGSL.signed(read(word(memory, offset, &out))), &out)

        case ("shader", "store", 3):
            let value = try pop()
            let offset = try pop()
            let memory = try buffer(pop())
            out.append(write(word(memory, offset, &out), Shader.Compiler.WGSL.unsigned(value)))

        case ("shader", "load_wide", 2):
            let offset = try pop()
            let memory = try buffer(pop())
            try make(.i64, .construct(Shader.Compiler.WGSL.wide, [read(word(memory, offset, &out)), read(word(memory, offset, plus: 1, &out))]), &out)

        case ("shader", "store_wide", 3):
            let value = try pop()
            let offset = try pop()
            let memory = try buffer(pop())
            out.append(write(word(memory, offset, &out), .member(value, "x")))
            out.append(write(word(memory, offset, plus: 1, &out), .member(value, "y")))

        case ("shader", "load_byte", 2):
            let offset = try pop()
            let memory = try buffer(pop())
            let place = word(memory, offset, &out)
            try make(.i32, Shader.Compiler.WGSL.signed(.binary(.binary(read(place), .right, Self.shift(offset)), .and, .u32(255))), &out)

        case ("shader", "store_byte", 3):
            let value = try pop()
            let offset = try pop()
            let memory = try buffer(pop())
            let shift = Self.shift(offset)
            let place = word(memory, offset, &out)
            let byte = W3C.WGSL.Expression.binary(.binary(Shader.Compiler.WGSL.unsigned(value), .and, .u32(255)), .left, shift)
            let mask = W3C.WGSL.Expression.unary(.complement, .binary(.u32(255), .left, shift))
            bytes = true
            out.append(.call("atomicAnd", [.unary(.address, place), mask]))
            out.append(.call("atomicOr", [.unary(.address, place), byte]))

        case ("shader", "local", 2):
            let length = try constant(pop())
            let number = try constant(pop())
            let count = max(0, max(arrays[number] ?? 0, length))
            arrays[number] = count
            out += (0..<UInt32(count)).map { .assign(.element(.name("shader_local\(number)"), .u32($0)), .u32(0)) }

        case ("shader", "local_load", 2):
            let offset = try pop()
            let number = try constant(pop())
            try make(.i32, Shader.Compiler.WGSL.signed(.element(.name("shader_local\(number)"), Shader.Compiler.WGSL.unsigned(offset))), &out)

        case ("shader", "local_store", 3):
            let value = try pop()
            let offset = try pop()
            let number = try constant(pop())
            out.append(.assign(.element(.name("shader_local\(number)"), Shader.Compiler.WGSL.unsigned(offset)), Shader.Compiler.WGSL.unsigned(value)))

        case ("shader", "lane", 0): push(.i32, .i32(0))
        case ("shader", "lanes", 0): push(.i32, .i32(1))
        case ("shader", "barrier", 0): break

        case ("shader", "prefix", 1), ("shader", "final", 1):
            push(.f32, try pop())

        case ("shader", "surface", 6):
            let corner = try arguments(2)
            let color = try arguments(4)
            surface = true
            let place = W3C.WGSL.Expression.construct(.vector(.u32, 2), corner.map(Shader.Compiler.WGSL.unsigned))
            let vector = W3C.WGSL.Expression.construct(.vector(.f32, 4), color)
            out.append(.call("textureStore", [.name(Shader.Compiler.WGSL.surface), place, vector]))

        case ("shader", "exp", 1), ("shader", "sin", 1), ("shader", "cos", 1), ("shader", "atan2", 2), ("shader", "pow", 2):
            try make(.f32, .call(name, kept(try arguments(count))), &out)

        case ("env", "powf", 2), ("env", "atan2f", 2), ("env", "tanf", 1), ("env", "atanf", 1):
            try make(.f32, .call(String(name.dropLast()), kept(try arguments(count))), &out)

        case ("env", "roundf", 1):
            try make(.f32, call(.round, [try pop()]), &out)

        case ("env", "fmodf", 2):
            let divisor = try pop()
            let value = try pop()
            try make(.f32, .binary(kept(value), .remainder, divisor), &out)

        case (_, "__extendhfsf2", 1):
            let half = try pop()
            try make(.f32, .member(.call("unpack2x16float", [Shader.Compiler.WGSL.unsigned(half)]), "x"), &out)

        case (_, "__truncsfhf2", 1):
            let value = try pop()
            let packed = W3C.WGSL.Expression.call("pack2x16float", [.construct(.vector(.f32, 2), [value, .f32(0)])])
            try make(.i32, Shader.Compiler.WGSL.signed(.binary(packed, .and, .u32(0xFFFF))), &out)

        default: throw .imported(module: from, name: name)
        }
    }

    mutating func kept(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        guard case .f32 = expression else { return expression }
        return call(.keepFloat, [expression])
    }

    mutating func kept(_ expressions: [W3C.WGSL.Expression]) -> [W3C.WGSL.Expression] {
        var all: [W3C.WGSL.Expression] = []
        all.reserveCapacity(expressions.count)
        for expression in expressions { all.append(kept(expression)) }
        return all
    }
}

extension Shader.Compiler.WGSL.Body {
    private mutating func word(_ base: W3C.WGSL.Expression, _ offset: UInt32) -> W3C.WGSL.Expression {
        call(stacked(base) ? .loadStack : .load, [at(base, offset)])
    }

    private func at(_ base: W3C.WGSL.Expression, _ offset: UInt32) -> W3C.WGSL.Expression {
        if let number = Self.number(base) { return .u32(UInt32(bitPattern: number) &+ offset) }
        let base = Shader.Compiler.WGSL.unsigned(base)
        return offset == 0 ? base : .binary(base, .plus, .u32(offset))
    }

    private mutating func bytes(_ count: UInt32, _ base: W3C.WGSL.Expression, _ address: W3C.WebAssembly.Instruction.Address) -> W3C.WGSL.Expression {
        if count == 4, address.alignment >= 2 { return word(base, address.offset) }
        var whole = call(.loadByte, [at(base, address.offset)])
        for place in 1..<count {
            whole = .binary(whole, .or, .binary(call(.loadByte, [at(base, address.offset &+ place)]), .left, .u32(8 &* place)))
        }
        return whole
    }

    private static func extended(_ bits: W3C.WGSL.Expression, _ width: UInt32) -> W3C.WGSL.Expression {
        .binary(.bitcast(.i32, .binary(bits, .left, .u32(32 - width))), .right, .u32(32 - width))
    }

    mutating func load(_ load: W3C.WebAssembly.Instruction.Load, _ address: W3C.WebAssembly.Instruction.Address, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let base = try pop(.i32)
        func wide(_ low: W3C.WGSL.Expression) -> W3C.WGSL.Expression { .construct(Shader.Compiler.WGSL.wide, [low, .u32(0)]) }
        switch load {
        case .i32Load: try make(.i32, Shader.Compiler.WGSL.signed(bytes(4, base, address)), &out)

        case .i64Load:
            let low = bytes(4, base, address)
            let high = bytes(4, base, .init(offset: address.offset &+ 4, alignment: address.alignment))
            try make(.i64, .construct(Shader.Compiler.WGSL.wide, [low, high]), &out)

        case .f32Load: try make(.f32, .bitcast(.f32, bytes(4, base, address)), &out)
        case .f64Load: throw .value(.f64, function: index)
        case .i32Load8S: try make(.i32, Self.extended(bytes(1, base, address), 8), &out)
        case .i32Load8U: try make(.i32, Shader.Compiler.WGSL.signed(bytes(1, base, address)), &out)
        case .i32Load16S: try make(.i32, Self.extended(bytes(2, base, address), 16), &out)
        case .i32Load16U: try make(.i32, Shader.Compiler.WGSL.signed(bytes(2, base, address)), &out)
        case .i64Load8S: try make(.i64, call(.extend, [Self.extended(bytes(1, base, address), 8)]), &out)
        case .i64Load8U: try make(.i64, wide(bytes(1, base, address)), &out)
        case .i64Load16S: try make(.i64, call(.extend, [Self.extended(bytes(2, base, address), 16)]), &out)
        case .i64Load16U: try make(.i64, wide(bytes(2, base, address)), &out)
        case .i64Load32S: try make(.i64, call(.extend, [Shader.Compiler.WGSL.signed(bytes(4, base, address))]), &out)
        case .i64Load32U: try make(.i64, wide(bytes(4, base, address)), &out)
        }
    }

    mutating func store(_ store: W3C.WebAssembly.Instruction.Store, _ address: W3C.WebAssembly.Instruction.Address, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        guard let value = top?.value else { throw .malformed(function: index) }
        let number = try pop()
        let base = try pop(.i32)
        func put(_ count: UInt32, _ bits: W3C.WGSL.Expression, _ address: W3C.WebAssembly.Instruction.Address, _ body: inout Self) {
            if count == 4, address.alignment >= 2 {
                let helper: Shader.Compiler.WGSL.Helper = body.stacked(base) ? .storeStack : .store
                body.helpers.insert(helper)
                out.append(.call(helper.rawValue, [body.at(base, address.offset), bits]))
            } else {
                body.helpers.insert(.storeByte)
                out += (0..<count).map { place in
                    let byte = place == 0 ? bits : W3C.WGSL.Expression.binary(bits, .right, .u32(8 &* place))
                    return .call(Shader.Compiler.WGSL.Helper.storeByte.rawValue, [body.at(base, address.offset &+ place), byte])
                }
            }
        }
        let bits: W3C.WGSL.Expression =
            switch value {
            case .f32: .bitcast(.u32, number)
            case .i64: .member(number, "x")
            default: Shader.Compiler.WGSL.unsigned(number)
            }
        switch store {
        case .i32Store, .f32Store, .i64Store32: put(4, bits, address, &self)

        case .i64Store:
            put(4, bits, address, &self)
            put(4, .member(number, "y"), .init(offset: address.offset &+ 4, alignment: address.alignment), &self)

        case .f64Store: throw .value(.f64, function: index)
        case .i32Store8, .i64Store8: put(1, bits, address, &self)
        case .i32Store16, .i64Store16: put(2, bits, address, &self)
        }
    }

    mutating func fill(_ out: inout [W3C.WGSL.Statement], copying: Bool) throws(Shader.Compiler.Error) {
        let count = try pop(.i32)
        let from = try pop(.i32)
        let to = try pop(.i32)
        made += 1
        let name = W3C.WGSL.Expression.name("t\(made)")
        out.append(.var(.u32, "t\(made)", .u32(0)))
        func place(_ base: W3C.WGSL.Expression) -> W3C.WGSL.Expression { .binary(Shader.Compiler.WGSL.unsigned(base), .plus, name) }
        if let whole = Self.number(count), whole % 4 == 0, (0...512).contains(whole), copying ? stacked(from) && stacked(to) : Self.number(from) == 0 && stacked(to) {
            let words = (0..<UInt32(whole) / 4).map { $0 * 4 }
            var values: [W3C.WGSL.Expression] = []
            values.reserveCapacity(words.count)
            for place in words {
                guard copying else {
                    values.append(.u32(0))
                    continue
                }
                made += 1
                out.append(.let("t\(made)", word(from, place)))
                values.append(.name("t\(made)"))
            }
            helpers.insert(.storeStack)
            for (place, value) in zip(words, values) { out.append(.call(Shader.Compiler.WGSL.Helper.storeStack.rawValue, [at(to, place), value])) }
            return
        }
        var body: [W3C.WGSL.Statement] = [.if(.unary(.not, .binary(name, .less, Shader.Compiler.WGSL.unsigned(count))), [.break])]
        helpers.insert(.storeByte)
        if copying {
            let length = Shader.Compiler.WGSL.unsigned(count)
            let backwards = W3C.WGSL.Expression.binary(Shader.Compiler.WGSL.unsigned(from), .less, Shader.Compiler.WGSL.unsigned(to))
            let step = W3C.WGSL.Expression.call("select", [name, .binary(.binary(length, .minus, .u32(1)), .minus, name), backwards])
            let source = call(.loadByte, [.binary(Shader.Compiler.WGSL.unsigned(from), .plus, step)])
            body.append(.call(Shader.Compiler.WGSL.Helper.storeByte.rawValue, [.binary(Shader.Compiler.WGSL.unsigned(to), .plus, step), source]))
        } else {
            body.append(.call(Shader.Compiler.WGSL.Helper.storeByte.rawValue, [place(to), Shader.Compiler.WGSL.unsigned(from)]))
        }
        body.append(.assign(name, .binary(name, .plus, .u32(1))))
        out.append(.loop(body))
    }
}

extension Shader.Compiler.WGSL.Body {
    mutating func numeric(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        switch numeric {
        case .i32Eqz: try unary(.i32, .i32, &out) { Shader.Compiler.WGSL.number(.binary($0, .equal, .i32(0))) }

        case .i64Eqz:
            try unary(.i64, .i32, &out) { Shader.Compiler.WGSL.number(.binary(.binary(.member($0, "x"), .or, .member($0, "y")), .equal, .u32(0))) }

        case .i32Eq, .i32Ne, .i32LtS, .i32LtU, .i32GtS, .i32GtU, .i32LeS, .i32LeU, .i32GeS, .i32GeU:
            try narrowComparison(numeric.offset(from: .i32Eq), &out)

        case .i64Eq, .i64Ne, .i64LtS, .i64LtU, .i64GtS, .i64GtU, .i64LeS, .i64LeU, .i64GeS, .i64GeU:
            try wideComparison(numeric.offset(from: .i64Eq), &out)

        case .f32Eq, .f32Ne, .f32Lt, .f32Gt, .f32Le, .f32Ge:
            let sign: W3C.WGSL.Expression.Binary =
                switch numeric {
                case .f32Eq: .equal
                case .f32Ne: .unequal
                case .f32Lt: .less
                case .f32Gt: .greater
                case .f32Le: .atMost
                default: .atLeast
                }
            let second = try pop(.f32)
            let first = kept(try pop(.f32))
            try make(.i32, Shader.Compiler.WGSL.number(.binary(first, sign, second)), &out)

        case .i32Clz: try unary(.i32, .i32, &out) { Shader.Compiler.WGSL.signed(.call("countLeadingZeros", [Shader.Compiler.WGSL.unsigned($0)])) }
        case .i32Ctz: try unary(.i32, .i32, &out) { Shader.Compiler.WGSL.signed(.call("countTrailingZeros", [Shader.Compiler.WGSL.unsigned($0)])) }
        case .i32Popcnt: try unary(.i32, .i32, &out) { Shader.Compiler.WGSL.signed(.call("countOneBits", [Shader.Compiler.WGSL.unsigned($0)])) }

        case .i32Add, .i32Sub, .i32Mul, .i32DivS, .i32DivU, .i32RemS, .i32RemU, .i32And, .i32Or, .i32Xor, .i32Shl, .i32ShrS, .i32ShrU,
            .i32Rotl, .i32Rotr:
            try narrow(numeric, &out)

        case .i64Clz: try wideCall(.leading, 1, &out)
        case .i64Ctz: try wideCall(.trailing, 1, &out)

        case .i64Popcnt:
            try unary(.i64, .i64, &out) {
                .construct(Shader.Compiler.WGSL.wide, [.binary(.call("countOneBits", [.member($0, "x")]), .plus, .call("countOneBits", [.member($0, "y")])), .u32(0)])
            }

        case .i64Add, .i64Sub, .i64Mul, .i64And, .i64Or, .i64Xor, .i64Shl, .i64ShrS, .i64ShrU, .i64Rotl, .i64Rotr:
            try wide(numeric, &out)

        case .i64DivS, .i64DivU, .i64RemS, .i64RemU: throw .instruction("\(numeric)", function: index)
        case .f32Abs: try unary(.f32, .f32, &out) { .bitcast(.f32, .binary(.bitcast(.u32, $0), .and, .u32(0x7FFF_FFFF))) }
        case .f32Neg: try unary(.f32, .f32, &out) { .bitcast(.f32, .binary(.bitcast(.u32, $0), .xor, .u32(0x8000_0000))) }
        case .f32Ceil: try floatCall("ceil", &out)
        case .f32Floor: try floatCall("floor", &out)
        case .f32Trunc: try floatCall("trunc", &out)

        case .f32Nearest: try floatCall("round", &out)
        case .f32Sqrt: try floatCall("sqrt", &out)
        case .f32Add: try floating(&out) { .binary($0, .plus, $1) }
        case .f32Sub: try floating(&out) { .binary($0, .minus, $1) }
        case .f32Mul: try floating(&out) { .binary($0, .times, $1) }
        case .f32Div: try floating(&out) { .binary($0, .over, $1) }

        case .f32Min:
            helpers.insert(.least)
            try floating(&out) { .call(Shader.Compiler.WGSL.Helper.least.rawValue, [$0, $1]) }

        case .f32Max:
            helpers.insert(.most)
            try floating(&out) { .call(Shader.Compiler.WGSL.Helper.most.rawValue, [$0, $1]) }

        case .f32Copysign:
            try floating(&out) {
                .bitcast(.f32, .binary(.binary(.bitcast(.u32, $0), .and, .u32(0x7FFF_FFFF)), .or, .binary(.bitcast(.u32, $1), .and, .u32(0x8000_0000))))
            }

        default: try conversion(numeric, &out)
        }
    }

    private mutating func unary(
        _ from: W3C.WebAssembly.Value,
        _ to: W3C.WebAssembly.Value,
        _ out: inout [W3C.WGSL.Statement],
        _ worked: (W3C.WGSL.Expression) -> W3C.WGSL.Expression
    ) throws(Shader.Compiler.Error) {
        let value = try pop(from)
        try make(to, worked(from == .f32 ? kept(value) : from == .i32 ? keptNarrow(value) : value), &out)
    }

    private mutating func floatCall(_ name: String, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let value = kept(try pop(.f32))
        try make(.f32, .call(name, [value]), &out)
    }

    private mutating func floating(_ out: inout [W3C.WGSL.Statement], _ worked: (W3C.WGSL.Expression, W3C.WGSL.Expression) -> W3C.WGSL.Expression) throws(Shader.Compiler.Error) {
        let second = try pop(.f32)
        let first = kept(try pop(.f32))
        try make(.f32, worked(first, second), &out)
    }

    private mutating func keptNarrow(_ expression: W3C.WGSL.Expression) -> W3C.WGSL.Expression {
        guard case .i32 = expression else { return expression }
        return call(.keep, [expression])
    }

    private mutating func narrowComparison(_ place: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let sign: W3C.WGSL.Expression.Binary =
            switch place {
            case 0: .equal
            case 1: .unequal
            case 2, 3: .less
            case 4, 5: .greater
            case 6, 7: .atMost
            default: .atLeast
            }
        let unsigned = place > 1 && place % 2 == 1
        let second = try pop(.i32)
        let first = keptNarrow(try pop(.i32))
        let compared: W3C.WGSL.Expression =
            unsigned ? .binary(Shader.Compiler.WGSL.unsigned(first), sign, Shader.Compiler.WGSL.unsigned(second)) : .binary(first, sign, second)
        try make(.i32, Shader.Compiler.WGSL.number(compared), &out)
    }

    private mutating func wideComparison(_ place: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let second = try pop(.i64)
        let first = try pop(.i64)
        let equal = W3C.WGSL.Expression.binary(.binary(.member(first, "x"), .equal, .member(second, "x")), .both, .binary(.member(first, "y"), .equal, .member(second, "y")))
        let less: Shader.Compiler.WGSL.Helper = place % 2 == 0 ? .lessSigned : .less
        let compared: W3C.WGSL.Expression =
            switch place {
            case 0: equal
            case 1: .unary(.not, equal)
            case 2, 3: call(less, [first, second])
            case 4, 5: call(less, [second, first])
            case 6, 7: .unary(.not, call(less, [second, first]))
            default: .unary(.not, call(less, [first, second]))
            }
        try make(.i32, Shader.Compiler.WGSL.number(compared), &out)
    }

    private mutating func narrow(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        var second = try pop(.i32)
        let first = try pop(.i32)
        if let a = Self.number(first), let b = Self.number(second), let whole = Self.worked(numeric, a, b) {
            push(.i32, .i32(whole))
            return
        }
        let divides = numeric == .i32DivS || numeric == .i32DivU || numeric == .i32RemS || numeric == .i32RemU
        if divides, Self.number(first) != nil || Self.number(second) == 0 { second = keptNarrow(second) }
        let x = Shader.Compiler.WGSL.unsigned(first)
        let y = Shader.Compiler.WGSL.unsigned(second)
        let count = W3C.WGSL.Expression.binary(y, .and, .u32(31))
        let worked: W3C.WGSL.Expression =
            switch numeric {
            case .i32Add: Shader.Compiler.WGSL.signed(.binary(x, .plus, y))
            case .i32Sub: Shader.Compiler.WGSL.signed(.binary(x, .minus, y))
            case .i32Mul: Shader.Compiler.WGSL.signed(.binary(x, .times, y))
            case .i32DivS: .binary(first, .over, second)
            case .i32RemS: .binary(first, .remainder, second)
            case .i32DivU: Shader.Compiler.WGSL.signed(.binary(x, .over, y))
            case .i32RemU: Shader.Compiler.WGSL.signed(.binary(x, .remainder, y))
            case .i32And: Shader.Compiler.WGSL.signed(.binary(x, .and, y))
            case .i32Or: Shader.Compiler.WGSL.signed(.binary(x, .or, y))
            case .i32Xor: Shader.Compiler.WGSL.signed(.binary(x, .xor, y))
            case .i32Shl: Shader.Compiler.WGSL.signed(.binary(x, .left, count))
            case .i32ShrS: .binary(first, .right, count)
            case .i32ShrU: Shader.Compiler.WGSL.signed(.binary(x, .right, count))
            case .i32Rotl: Shader.Compiler.WGSL.signed(.binary(.binary(x, .left, count), .or, .binary(x, .right, .binary(.binary(.u32(32), .minus, count), .and, .u32(31)))))
            default: Shader.Compiler.WGSL.signed(.binary(.binary(x, .right, count), .or, .binary(x, .left, .binary(.binary(.u32(32), .minus, count), .and, .u32(31)))))
            }
        let address =
            stacked(first) != stacked(second)
            && (numeric == .i32Add || numeric == .i32Sub || (numeric == .i32Or && (Self.number(first) ?? Self.number(second)) != nil))
        try make(.i32, worked, &out)
        if address { stacked.insert("t\(made)") }
    }

    private static func worked(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ a: Int32, _ b: Int32) -> Int32? {
        let x = UInt32(bitPattern: a)
        let y = UInt32(bitPattern: b)
        let count = y & 31
        switch numeric {
        case .i32Add: return a &+ b
        case .i32Sub: return a &- b
        case .i32Mul: return a &* b

        case .i32DivS:
            let (whole, stops) = a.dividedReportingOverflow(by: b)
            return stops ? nil : whole

        case .i32RemS:
            let (whole, _) = a.dividedReportingOverflow(by: b)
            return b == 0 ? nil : a &- whole &* b

        case .i32DivU: return y == 0 ? nil : Int32(bitPattern: x / y)
        case .i32RemU: return y == 0 ? nil : Int32(bitPattern: x % y)
        case .i32And: return a & b
        case .i32Or: return a | b
        case .i32Xor: return a ^ b
        case .i32Shl: return Int32(bitPattern: x << count)
        case .i32ShrS: return a >> count
        case .i32ShrU: return Int32(bitPattern: x >> count)
        case .i32Rotl: return Int32(bitPattern: x << count | x >> ((32 - count) & 31))
        default: return Int32(bitPattern: x >> count | x << ((32 - count) & 31))
        }
    }

    private mutating func wideCall(_ helper: Shader.Compiler.WGSL.Helper, _ count: Int, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        var arguments: [W3C.WGSL.Expression] = []
        for _ in 0..<count { arguments.insert(try pop(.i64), at: 0) }
        try make(.i64, call(helper, arguments), &out)
    }

    private mutating func wide(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        let second = try pop(.i64)
        let first = try pop(.i64)
        if let a = Shader.Compiler.WGSL.wideNumber(first), let b = Shader.Compiler.WGSL.wideNumber(second) {
            let count = b & 63
            let whole: UInt64 =
                switch numeric {
                case .i64Add: a &+ b
                case .i64Sub: a &- b
                case .i64Mul: a &* b
                case .i64And: a & b
                case .i64Or: a | b
                case .i64Xor: a ^ b
                case .i64Shl: a << count
                case .i64ShrU: a >> count
                case .i64ShrS: UInt64(bitPattern: Int64(bitPattern: a) >> count)
                case .i64Rotl: a << count | a >> ((64 - count) & 63)
                default: a >> count | a << ((64 - count) & 63)
                }
            push(.i64, Shader.Compiler.WGSL.wide(whole))
            return
        }
        func parts(_ sign: W3C.WGSL.Expression.Binary) -> W3C.WGSL.Expression {
            .construct(Shader.Compiler.WGSL.wide, [.binary(.member(first, "x"), sign, .member(second, "x")), .binary(.member(first, "y"), sign, .member(second, "y"))])
        }
        let count = W3C.WGSL.Expression.member(second, "x")
        let worked: W3C.WGSL.Expression
        switch numeric {
        case .i64Add: worked = call(.add, [first, second])
        case .i64Sub: worked = call(.subtract, [first, second])
        case .i64Mul: worked = call(.multiply, [first, second])
        case .i64And: worked = parts(.and)
        case .i64Or: worked = parts(.or)
        case .i64Xor: worked = parts(.xor)
        case .i64Shl: worked = call(.left, [first, count])
        case .i64ShrU: worked = call(.right, [first, count])
        case .i64ShrS: worked = call(.rightSigned, [first, count])

        default:
            let back = W3C.WGSL.Expression.binary(.binary(.u32(64), .minus, .binary(count, .and, .u32(63))), .and, .u32(63))
            let (one, other): (Shader.Compiler.WGSL.Helper, Shader.Compiler.WGSL.Helper) = numeric == .i64Rotl ? (.left, .right) : (.right, .left)
            let a = call(one, [first, count])
            let b = call(other, [first, back])
            worked = .construct(Shader.Compiler.WGSL.wide, [.binary(.member(a, "x"), .or, .member(b, "x")), .binary(.member(a, "y"), .or, .member(b, "y"))])
        }
        try make(.i64, worked, &out)
    }

    private mutating func conversion(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [W3C.WGSL.Statement]) throws(Shader.Compiler.Error) {
        switch numeric {
        case .i32WrapI64: try unary(.i64, .i32, &out) { Shader.Compiler.WGSL.signed(.member($0, "x")) }
        case .i32TruncF32S: try unary(.f32, .i32, &out) { .construct(.i32, [$0]) }
        case .i32TruncF32U: try unary(.f32, .i32, &out) { Shader.Compiler.WGSL.signed(.construct(.u32, [$0])) }

        case .i64ExtendI32S:
            let value = try pop(.i32)
            if let number = Self.number(value) {
                push(.i64, Shader.Compiler.WGSL.wide(UInt64(bitPattern: Int64(number))))
            } else {
                try make(.i64, call(.extend, [value]), &out)
            }

        case .i64ExtendI32U:
            let value = try pop(.i32)
            if let number = Self.number(value) {
                push(.i64, Shader.Compiler.WGSL.wide(UInt64(UInt32(bitPattern: number))))
            } else {
                try make(.i64, .construct(Shader.Compiler.WGSL.wide, [Shader.Compiler.WGSL.unsigned(value), .u32(0)]), &out)
            }

        case .i64TruncF32S:
            let value = try pop(.f32)
            try make(.i64, call(.truncate, [value]), &out)

        case .i64TruncF32U:
            let value = try pop(.f32)
            try make(.i64, call(.truncateUnsigned, [value]), &out)

        case .f32ConvertI32S: try unary(.i32, .f32, &out) { .construct(.f32, [$0]) }
        case .f32ConvertI32U: try unary(.i32, .f32, &out) { .construct(.f32, [Shader.Compiler.WGSL.unsigned($0)]) }

        case .f32ConvertI64S:
            let value = try pop(.i64)
            try make(.f32, call(.convert, [value]), &out)

        case .f32ConvertI64U:
            let value = try pop(.i64)
            try make(.f32, call(.convertUnsigned, [value]), &out)

        case .i32ReinterpretF32: try unary(.f32, .i32, &out) { .bitcast(.i32, $0) }
        case .f32ReinterpretI32: try unary(.i32, .f32, &out) { .bitcast(.f32, $0) }
        case .i32Extend8S: try unary(.i32, .i32, &out) { .binary(.binary($0, .left, .u32(24)), .right, .u32(24)) }
        case .i32Extend16S: try unary(.i32, .i32, &out) { .binary(.binary($0, .left, .u32(16)), .right, .u32(16)) }

        case .i64Extend8S, .i64Extend16S, .i64Extend32S:
            let value = try pop(.i64)
            let shift: UInt32 = numeric == .i64Extend8S ? 24 : numeric == .i64Extend16S ? 16 : 0
            let low = W3C.WGSL.Expression.bitcast(.i32, .member(value, "x"))
            try make(.i64, call(.extend, [shift == 0 ? low : .binary(.binary(low, .left, .u32(shift)), .right, .u32(shift))]), &out)

        default: throw .value(.f64, function: index)
        }
    }
}
