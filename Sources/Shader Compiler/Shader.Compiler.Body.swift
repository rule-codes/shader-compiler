internal import Apple_Metal_Shading_Language
internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler {
    struct Body {

        let module: W3C.WebAssembly.Module
        let key: Shader.Compiler.Key
        let surveyed: [Int: Shader.Compiler.Use]
        let numbering: [Int: [Int: Shader.Compiler.Access]]
        let unread: [Int: Set<Int>]
        var numbered: [Int: Shader.Compiler.Access] = [:]
        var reads: [Int: Int] = [:]
        var locals: [W3C.WebAssembly.Value] = []
        var results: [W3C.WebAssembly.Value] = []
        var stack: [Entry] = []
        var base = 0
        var frames: [Frame] = []
        var made = 0
        var blocks: UInt32 = 0
        var branches = false
        var use = Use()
        var fixed: [Int: Int32] = [:]
        var frame: Int32 = 0

        var entry = false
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

extension Shader.Compiler.Body {
    var index: Int { key.index }

    static let target = Apple.MetalShadingLanguage.Expression.name("target")

    mutating func function() throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Function {
        guard let function = module.function(at: index), let signature = module.signature(at: index), signature.results.count < 2 else {
            throw .malformed(function: index)
        }
        locals = signature.parameters + function.locals
        results = signature.results
        var parameters = [Apple.MetalShadingLanguage.Function.Parameter(Shader.Compiler.Unit.stateKind, "s")]
        parameters.reserveCapacity(1 + locals.count)
        var head: [Apple.MetalShadingLanguage.Statement] = []
        head.reserveCapacity(locals.count)
        for (number, value) in locals.enumerated() {
            let kind = try kind(value)
            if let access = numbering[index]?[number] {
                parameters.append(.init(.pointer(.uint, .device, constant: !access.written), "l\(number)"))
            } else if number < signature.parameters.count {
                parameters.append(.init(kind, "l\(number)"))
            } else {
                head.append(.declare(kind, "l\(number)", Self.zero(value)))
            }
        }
        frame = Self.frame(of: function.body)
        var body: [Apple.MetalShadingLanguage.Statement] = []
        let ended = try write(function.body, into: &body)
        if !ended, let result = results.first {
            body.append(.return(try pop(result)))
        }
        if branches { head.append(.declare(.uint, "target", .uint(0))) }
        return .init(
            role: .inlined,
            result: try results.first.map { value throws(Shader.Compiler.Error) in try kind(value) } ?? .void,
            name: key.name,
            parameters: parameters,
            body: head + body
        )
    }

    private static func frame(of body: [W3C.WebAssembly.Instruction]) -> Int32 {
        for (first, (second, third)) in zip(body, zip(body.dropFirst(), body.dropFirst(2))) {
            if case .globalGet(0) = first, case .i32(let size) = second, size > 0, third == .numeric(.i32Sub) { return size }
        }
        return 0
    }

    func kind(_ value: W3C.WebAssembly.Value) throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Kind {
        try value.metal(in: index)
    }

    static func zero(_ value: W3C.WebAssembly.Value) -> Apple.MetalShadingLanguage.Expression {
        switch value {
        case .i64: .convert(.long, [.ulong(0)])
        case .f32: .float(0)
        default: .convert(.int, [.uint(0)])
        }
    }
}

extension Shader.Compiler.Body {
    mutating func pop(_ value: W3C.WebAssembly.Value? = nil) throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Expression {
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

    func stacked(_ expression: Apple.MetalShadingLanguage.Expression) -> Bool {
        if case .name(let name) = expression { stacked.contains(name) } else { false }
    }

    mutating func push(_ value: W3C.WebAssembly.Value, _ expression: Apple.MetalShadingLanguage.Expression) {
        stack.append(.init(value: value, expression: expression))
    }

    mutating func make(_ value: W3C.WebAssembly.Value, _ expression: Apple.MetalShadingLanguage.Expression, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        made += 1
        out.append(.declare(try kind(value), "t\(made)", expression))
        push(value, .name("t\(made)"))
    }

    mutating func keep(local: Int? = nil, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        for place in stack.indices {
            guard let held = self.local(stack[place].expression), local.map({ held == $0 }) ?? true, numbering[index]?[held] == nil else { continue }
            made += 1
            out.append(.declare(try kind(stack[place].value), "t\(made)", stack[place].expression))
            if stacked(stack[place].expression) { stacked.insert("t\(made)") }
            stack[place].expression = .name("t\(made)")
        }
    }

    mutating func write(_ instructions: [W3C.WebAssembly.Instruction], into out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) -> Bool {
        for instruction in instructions where try step(instruction, &out) { return true }
        return false
    }

    private mutating func step(_ instruction: W3C.WebAssembly.Instruction, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) -> Bool {
        switch instruction {
        case .block(let block, let body): return try open(block, body, &out) { unit, out throws(Shader.Compiler.Error) in try unit.write(body, into: &out) }
        case .loop(let block, let body): return try open(block, body, loop: true, &out) { unit, out throws(Shader.Compiler.Error) in try unit.write(body, into: &out) }

        case .if(let block, let then, let otherwise):
            let condition = Apple.MetalShadingLanguage.Expression.binary(try pop(.i32), .unequal, .uint(0))
            return try open(block, then + otherwise, &out) { unit, out throws(Shader.Compiler.Error) in
                try unit.choose(condition, then: then, otherwise: otherwise, &out)
            }

        case .br(let label):
            try branch(label, &out)
            return true

        case .brIf(let label):
            let condition = try pop(.i32)
            var taken: [Apple.MetalShadingLanguage.Statement] = []
            try branch(label, &taken)
            out.append(.if(.binary(condition, .unequal, .uint(0)), taken))
            return false

        case .brTable(let labels, let otherwise):
            let chosen = try pop(.i32)
            var number: UInt32 = 0
            for label in labels {
                var taken: [Apple.MetalShadingLanguage.Statement] = []
                try branch(label, &taken)
                out.append(.if(.binary(chosen, .equal, .uint(number)), taken))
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
        _ condition: Apple.MetalShadingLanguage.Expression,
        then: [W3C.WebAssembly.Instruction],
        otherwise: [W3C.WebAssembly.Instruction],
        _ out: inout [Apple.MetalShadingLanguage.Statement]
    ) throws(Shader.Compiler.Error) -> Bool {
        let known = (fixed, stacked)
        var first: [Apple.MetalShadingLanguage.Statement] = []
        let firstEnds = try write(then, into: &first)
        if !firstEnds { try give(&first) }
        clear()
        (fixed, stacked) = known
        var second: [Apple.MetalShadingLanguage.Statement] = []
        let secondEnds = try write(otherwise, into: &second)
        if !secondEnds { try give(&second) }
        out.append(.if(condition, first, else: second))
        return true
    }

    private mutating func give(_ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        guard let result = frames.last?.result else { return }
        out.append(.assign(.name(result.name), try pop(result.value)))
    }

    private mutating func open(
        _ block: W3C.WebAssembly.Instruction.Block,
        _ inside: [W3C.WebAssembly.Instruction],
        loop: Bool = false,
        _ out: inout [Apple.MetalShadingLanguage.Statement],
        _ body: (inout Self, inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) -> Bool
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
            out.append(.declare(try kind(value), "t\(made)", Self.zero(value)))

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
        var inner: [Apple.MetalShadingLanguage.Statement] = []
        let ended = try body(&self, &inner)
        if !ended { try give(&inner) }
        clear()
        base = outer
        let named = frames.popLast()?.named == true
        if loop {
            if !ended { inner.append(.break) }
            out.append(.while(.bool(true), inner))
        } else {
            out.append(.once(inner))
        }
        if named, !loop {
            out.append(.if(.binary(Self.target, .equal, .uint(id)), [.assign(Self.target, .uint(0))]))
        }
        if let around = frames.last, frames.contains(where: { $0.named }) {
            let goes: [Apple.MetalShadingLanguage.Statement] =
                around.loop && around.named
                ? [.if(.binary(Self.target, .equal, .uint(around.id)), [.assign(Self.target, .uint(0)), .continue]), .break]
                : [.break]
            out.append(.if(.binary(Self.target, .unequal, .uint(0)), goes))
        }
        forget(changed)
        if let result { push(result.value, .name(result.name)) }
        return false
    }

    private mutating func branch(_ label: Int, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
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
            out.append(.assign(Self.target, .uint(frames[place].id)))
        }
        out.append(label == 0 && frames[place].loop ? .continue : .break)
    }
}

extension Shader.Compiler.Body {
    mutating func plain(_ instruction: W3C.WebAssembly.Instruction, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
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
            try make(value, .conditional(.binary(condition, .unequal, .uint(0)), first, second), &out)

        case .localGet(let number):
            guard (0..<locals.count).contains(number) else { throw .malformed(function: index) }
            if let fixed = fixed[number] {
                push(.i32, .convert(.int, [.uint(UInt32(bitPattern: fixed))]))
            } else {
                reads[number, default: 0] += 1
                push(locals[number], .name("l\(number)"))
            }

        case .localSet(let number): try set(number, try pop(), &out)

        case .localTee(let number):
            guard let entry = top else { throw .malformed(function: index) }
            _ = try pop()
            try set(number, entry.expression, &out)
            if let whole = fixed[number] {
                push(.i32, .convert(.int, [.uint(UInt32(bitPattern: whole))]))
            } else {
                reads[number, default: 0] += 1
                push(entry.value, .name("l\(number)"))
            }

        case .globalGet(let number):
            guard (0..<module.globals.count).contains(number) else { throw .malformed(function: index) }
            try make(module.globals[number].kind.value, .member(Shader.Compiler.Unit.state, "g\(number)"), &out)
            if number == 0 { stacked.insert("t\(made)") }

        case .globalSet(let number): out.append(.assign(.member(Shader.Compiler.Unit.state, "g\(number)"), try pop()))
        case .i32(let number): push(.i32, .convert(.int, [.uint(UInt32(bitPattern: number))]))
        case .i64(let number): push(.i64, .convert(.long, [.ulong(UInt64(bitPattern: number))]))
        case .f32(let bits): push(.f32, .float(bits))
        case .f64: throw .value(.f64, function: index)
        case .load(let load, let address) where address.memory == 0: try self.load(load, address, &out)
        case .store(let store, let address) where address.memory == 0: try self.store(store, address, &out)
        case .memoryCopy(to: 0, from: 0): try fill(&out, copying: true)
        case .memoryFill(0): try fill(&out, copying: false)
        case .numeric(let numeric): try self.numeric(numeric, &out)

        case .saturating(let saturating):
            let value = try pop(.f32)
            switch saturating {
            case .i32TruncSatF32S: try make(.i32, .convert(.int, [value]), &out)
            case .i32TruncSatF32U: try make(.i32, .convert(.int, [.convert(.uint, [value])]), &out)
            case .i64TruncSatF32S: try make(.i64, .convert(.long, [value]), &out)
            case .i64TruncSatF32U: try make(.i64, .convert(.long, [.convert(.ulong, [value])]), &out)
            default: throw .value(.f64, function: index)
            }

        case .call(let callee): try call(callee, &out)
        default: throw .instruction("\(instruction)", function: index)
        }
    }

    private mutating func set(_ number: Int, _ value: Apple.MetalShadingLanguage.Expression, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        guard (0..<locals.count).contains(number) else { throw .malformed(function: index) }
        fixed[number] = locals[number] == .i32 ? Self.number(value) : nil
        let address = stacked(value)
        try keep(local: number, &out)
        if address { stacked.insert("l\(number)") } else { stacked.remove("l\(number)") }
        if value != .name("l\(number)") { out.append(.assign(.name("l\(number)"), value)) }
    }

    private mutating func arguments(_ count: Int) throws(Shader.Compiler.Error) -> [Apple.MetalShadingLanguage.Expression] {
        var given: [Apple.MetalShadingLanguage.Expression] = []
        given.reserveCapacity(count)
        while given.count < count { given.append(try pop()) }
        given.reverse()
        return given
    }

    private mutating func call(_ callee: Int, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        let imported = module.imported
        guard let signature = module.signature(at: callee) else { throw .malformed(function: index) }
        if (0..<imported.count).contains(callee) {
            try outside(imported[callee].module, imported[callee].name, signature.parameters.count, &out)
            return
        }
        let arguments = try arguments(signature.parameters.count)
        var called = Shader.Compiler.Key(index: callee)
        if let its = surveyed[callee] { called.constants = key.constants.intersection(its.fixed) }
        use.calls.insert(called)
        var given: [Apple.MetalShadingLanguage.Expression] = []
        given.reserveCapacity(arguments.count)
        for (place, argument) in arguments.enumerated() {
            if let access = numbering[callee]?[place] {
                given.append(try buffer(argument, access))
            } else if unread[callee]?.contains(place) == true {
                if let local = local(argument) { reads[local, default: 0] -= 1 }
                given.append(Self.zero(signature.parameters[place]))
            } else {
                if let local = local(argument), numbering[index]?[local] != nil { throw .constant(function: index) }
                given.append(argument)
            }
        }
        let call = Apple.MetalShadingLanguage.Expression.call(called.name, [Shader.Compiler.Unit.state] + given)
        if let result = signature.results.first {
            try make(result, call, &out)
        } else {
            out.append(.evaluate(call))
        }
    }

    static func wideNumber(_ expression: Apple.MetalShadingLanguage.Expression) -> UInt64? {
        guard case .convert(.long, let values) = expression, case .ulong(let bits)? = values.first else { return nil }
        return bits
    }

    static func number(_ expression: Apple.MetalShadingLanguage.Expression?) -> Int32? {
        guard case .convert(.int, let values)? = expression, values.count == 1, case .uint(let bits)? = values.first else { return nil }
        return Int32(bitPattern: bits)
    }

    private func component(_ expression: Apple.MetalShadingLanguage.Expression) throws(Shader.Compiler.Error) -> UInt32 {
        guard let number = Self.number(expression), (0..<4).contains(number) else { throw .constant(function: index) }
        return UInt32(number)
    }

    private func constant(_ expression: Apple.MetalShadingLanguage.Expression) throws(Shader.Compiler.Error) -> Int32 {
        guard let number = Self.number(expression) else { throw .constant(function: index) }
        return number
    }

    private func local(_ expression: Apple.MetalShadingLanguage.Expression) -> Int? {
        guard case .name(let name) = expression, name.hasPrefix("l") else { return nil }
        return Int(name.dropFirst())
    }

    private mutating func buffer(_ expression: Apple.MetalShadingLanguage.Expression, _ access: Shader.Compiler.Access) throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Expression {
        if let number = Self.number(expression) {
            if access.written { use.writes.insert(number) } else { use.reads.insert(number) }
            return .member(Shader.Compiler.Unit.state, access.written ? "w\(number)" : "r\(number)")
        }
        guard !entry, let local = local(expression),
            let signature = module.signature(at: index), (0..<signature.parameters.count).contains(local),
            module.function(at: index)?.body.assigned.contains(local) == false
        else { throw .constant(function: index) }
        if numbered[local]?.written != true { numbered[local] = access }
        return expression
    }

    private mutating func outside(
        _ from: String,
        _ name: String,
        _ count: Int,
        _ out: inout [Apple.MetalShadingLanguage.Statement]
    ) throws(Shader.Compiler.Error) {
        func word(_ pointer: Apple.MetalShadingLanguage.Expression, _ offset: Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression {
            if case .convert(.int, let values) = offset, case .uint(let known)? = values.first {
                return .element(pointer, .uint(known >> 2))
            }
            return .element(pointer, .binary(.convert(.uint, [offset]), .right, .uint(2)))
        }
        func byte(_ pointer: Apple.MetalShadingLanguage.Expression, _ offset: Apple.MetalShadingLanguage.Expression, constant: Bool) -> Apple.MetalShadingLanguage.Expression {
            return .element(
                .pointer(.pointer(.scalar(.uchar), .device, constant: constant), pointer),
                .convert(.uint, [offset])
            )
        }
        let state = Shader.Compiler.Unit.state
        switch (from, name, count) {
        case ("shader", "load", 2):
            let offset = try pop()
            let number = try pop()
            if let number = Self.number(number), Self.number(offset) != nil {
                let constant = key.constants.contains(number)
                use.fixed.insert(number)
                if constant { use.constants.insert(number) } else if surveyed[index] != nil { use.reads.insert(number) }
                try make(.i32, .convert(.int, [word(.member(Shader.Compiler.Unit.state, constant ? "c\(number)" : "r\(number)"), offset)]), &out)
                return
            }
            let memory = try buffer(number, .init())
            try make(.i32, .convert(.int, [word(memory, offset)]), &out)

        case ("shader", "store", 3):
            let value = try pop()
            let offset = try pop()
            let number = try pop()
            let memory = try buffer(number, .init(written: true))
            out.append(.assign(word(memory, offset), .convert(.uint, [value])))

        case ("shader", "result", 2):
            let value = try pop()
            let component = try constant(pop())
            use.results.insert(component)
            out.append(.assign(.member(Shader.Compiler.Unit.state, "result\(component)"), value))

        case ("shader", "load_wide", 2):
            let offset = try pop()
            let number = try pop()
            let place: Apple.MetalShadingLanguage.Expression
            let memory: Apple.MetalShadingLanguage.Expression
            var space = Apple.MetalShadingLanguage.Space.device
            if let number = Self.number(number), let known = Self.number(offset) {
                let constant = key.constants.contains(number)
                use.fixed.insert(number)
                if constant { use.constants.insert(number) } else if surveyed[index] != nil { use.reads.insert(number) }
                memory = .member(Shader.Compiler.Unit.state, constant ? "c\(number)" : "r\(number)")
                if constant { space = .constant }
                place = .uint(UInt32(bitPattern: known) >> 3)
            } else {
                memory = try buffer(number, .init())
                place = .binary(.convert(.uint, [offset]), .right, .uint(3))
            }
            let pair = Apple.MetalShadingLanguage.Kind.vector(.uint, 2)
            let wide = Apple.MetalShadingLanguage.Expression.element(.pointer(.pointer(pair, space, constant: space == .device), memory), place)
            try make(.i64, .convert(.long, [.bits(.ulong, wide)]), &out)

        case ("shader", "store_wide", 3):
            let value = try pop()
            let offset = try pop()
            let number = try pop()
            let memory = try buffer(number, .init(written: true))
            let place = Apple.MetalShadingLanguage.Expression.binary(.convert(.uint, [offset]), .right, .uint(3))
            let pair = Apple.MetalShadingLanguage.Kind.vector(.uint, 2)
            out.append(
                .assign(.element(.pointer(.pointer(pair, .device), memory), place), .bits(pair, .convert(.ulong, [value])))
            )

        case ("shader", "local", 2):
            let length = try constant(pop())
            let number = try constant(pop())
            let count = max(0, max(use.locals[number] ?? 0, length))
            use.locals[number] = count
            let array = Apple.MetalShadingLanguage.Expression.member(Shader.Compiler.Unit.state, "local\(number)")
            out += (0..<UInt32(count)).map { .assign(.element(array, .uint($0)), .uint(0)) }

        case ("shader", "local_load", 2):
            let offset = try pop()
            let number = try constant(pop())
            try make(.i32, .convert(.int, [.element(.member(Shader.Compiler.Unit.state, "local\(number)"), .convert(.uint, [offset]))]), &out)

        case ("shader", "local_store", 3):
            let value = try pop()
            let offset = try pop()
            let number = try constant(pop())
            out.append(.assign(.element(.member(Shader.Compiler.Unit.state, "local\(number)"), .convert(.uint, [offset])), .convert(.uint, [value])))

        case ("shader", "load_byte", 2):
            let offset = try pop()
            let number = try pop()
            let memory = try buffer(number, .init())
            try make(.i32, .convert(.int, [byte(memory, offset, constant: true)]), &out)

        case ("shader", "store_byte", 3):
            let value = try pop()
            let offset = try pop()
            let number = try pop()
            let memory = try buffer(number, .init(written: true))
            out.append(.assign(byte(memory, offset, constant: false), .convert(.scalar(.uchar), [value])))

        case ("shader", "lane", 0), ("shader", "lanes", 0):
            use.lanes = true
            try make(.i32, .convert(.int, [.member(Shader.Compiler.Unit.state, name)]), &out)

        case ("shader", "barrier", 0):
            out.append(.evaluate(.call("simdgroup_barrier", [.name("mem_flags::mem_device")])))

        case ("shader", "prefix", 1):
            try make(.f32, .call("simd_prefix_inclusive_sum", [try pop()]), &out)

        case ("shader", "final", 1):
            let value = try pop()
            use.lanes = true
            let last = Apple.MetalShadingLanguage.Expression.binary(.member(Shader.Compiler.Unit.state, "lanes"), .minus, .uint(1))
            try make(.f32, .call("simd_broadcast", [value, .convert(.scalar(.ushort), [last])]), &out)

        case ("shader", "surface", 6):
            let corner = try arguments(2)
            let color = try arguments(4)
            use.surface = true
            let place = Apple.MetalShadingLanguage.Expression.convert(.vector(.uint, 2), corner.map { .convert(.uint, [$0]) })
            let vector = Apple.MetalShadingLanguage.Expression.convert(.vector(.float, 4), color)
            out.append(.evaluate(.call("\(Apple.MetalShadingLanguage.Expression.member(Shader.Compiler.Unit.state, "surface")).write", [vector, place])))

        case ("shader", "texture_load", 3), ("shader", "texture_sample", 3):
            let place = try arguments(2)
            let number = try constant(pop())
            use.textures.insert(number)
            use.texel = true
            let texture = "\(Apple.MetalShadingLanguage.Expression.member(state, "t\(number)"))"
            let read: Apple.MetalShadingLanguage.Expression
            if name == "texture_load" {
                read = .call("\(texture).read", [.convert(.vector(.uint, 2), place.map { .convert(.uint, [$0]) })])
            } else {
                use.samples = true
                let size = Apple.MetalShadingLanguage.Expression.convert(.vector(.float, 2), [.call("\(texture).get_width", []), .call("\(texture).get_height", [])])
                let point = Apple.MetalShadingLanguage.Expression.binary(.convert(.vector(.float, 2), place), .over, size)
                read = .call("\(texture).sample", [.member(state, "between"), point])
            }
            out.append(.assign(.member(state, "texel"), read))

        case ("shader", "texel", 1):
            let lane = try pop()
            use.texel = true
            try make(.f32, .element(.member(state, "texel"), .uint(try component(lane))), &out)

        case ("shader", "texture_store", 7):
            let corner = try arguments(2)
            let color = try arguments(4)
            let number = try constant(pop())
            use.stores.insert(number)
            let place = Apple.MetalShadingLanguage.Expression.convert(.vector(.uint, 2), corner.map { .convert(.uint, [$0]) })
            let vector = Apple.MetalShadingLanguage.Expression.convert(.vector(.float, 4), color)
            out.append(.evaluate(.call("\(Apple.MetalShadingLanguage.Expression.member(state, "u\(number)")).write", [vector, place])))

        case ("shader", "position", 4):
            let value = try arguments(4)
            use.position = true
            out.append(.assign(.member(state, "position"), .convert(.vector(.float, 4), value)))

        case ("shader", "vary", 5):
            let value = try arguments(4)
            let place = try constant(pop())
            use.handed[place] = false
            out.append(.assign(.member(state, "v\(place)"), .convert(.vector(.float, 4), value)))

        case ("shader", "vary_flat", 5):
            let value = try arguments(4)
            let place = try constant(pop())
            use.handed[place] = true
            out.append(.assign(.member(state, "f\(place)"), .convert(.vector(.uint, 4), value.map { .convert(.uint, [$0]) })))

        case ("shader", "varying", 2):
            let lane = try pop()
            let place = try constant(pop())
            use.taken[place] = false
            try make(.f32, .element(.member(state, "v\(place)"), .uint(try component(lane))), &out)

        case ("shader", "varying_flat", 2):
            let lane = try pop()
            let place = try constant(pop())
            use.taken[place] = true
            try make(.i32, .convert(.int, [.element(.member(state, "f\(place)"), .uint(try component(lane)))]), &out)

        case ("shader", "exp", 1), ("shader", "sin", 1), ("shader", "cos", 1), ("shader", "atan2", 2), ("shader", "pow", 2):
            try make(.f32, .call(name, try arguments(count)), &out)

        case ("env", "powf", 2), ("env", "atan2f", 2), ("env", "tanf", 1), ("env", "atanf", 1), ("env", "roundf", 1), ("env", "fmodf", 2):
            try make(.f32, .call(String(name.dropLast()), try arguments(count)), &out)

        case (_, "__extendhfsf2", 1):
            let half = try pop()
            try make(.f32, .convert(.float, [.bits(.scalar(.half), .convert(.scalar(.ushort), [half]))]), &out)

        case (_, "__truncsfhf2", 1):
            let value = try pop()
            let bits = Apple.MetalShadingLanguage.Expression.bits(.scalar(.ushort), .convert(.scalar(.half), [value]))
            try make(.i32, .convert(.int, [.convert(.uint, [bits])]), &out)

        default: throw .imported(module: from, name: name)
        }
    }
}

extension Shader.Compiler.Body {

    private mutating func word(_ base: Apple.MetalShadingLanguage.Expression, _ offset: UInt32) -> Apple.MetalShadingLanguage.Expression {
        call(stacked(base) ? .loadStack : .load, [at(base, offset)])
    }

    private mutating func call(_ helper: Shader.Compiler.Helper, _ arguments: [Apple.MetalShadingLanguage.Expression]) -> Apple.MetalShadingLanguage.Expression {
        use.helpers.insert(helper)
        return .call(helper.rawValue, [Shader.Compiler.Unit.state] + arguments)
    }

    private func at(_ base: Apple.MetalShadingLanguage.Expression, _ offset: UInt32) -> Apple.MetalShadingLanguage.Expression {
        let base = Apple.MetalShadingLanguage.Expression.convert(.uint, [base])
        return offset == 0 ? base : .binary(base, .plus, .uint(offset))
    }

    private mutating func bytes(_ count: UInt32, _ base: Apple.MetalShadingLanguage.Expression, _ address: W3C.WebAssembly.Instruction.Address) -> Apple.MetalShadingLanguage.Expression {
        if count == 4, address.alignment >= 2 { return word(base, address.offset) }
        var whole = call(.loadByte, [at(base, address.offset)])
        for place in 1..<count {
            whole = .binary(whole, .or, .binary(call(.loadByte, [at(base, address.offset &+ place)]), .left, .uint(8 &* place)))
        }
        return whole
    }

    private mutating func double(_ base: Apple.MetalShadingLanguage.Expression, _ address: W3C.WebAssembly.Instruction.Address) -> Apple.MetalShadingLanguage.Expression {
        let low = bytes(4, base, address)
        let high = bytes(4, base, .init(offset: address.offset &+ 4, alignment: address.alignment))
        return .convert(.long, [.binary(.convert(.ulong, [low]), .or, .binary(.convert(.ulong, [high]), .left, .uint(32)))])
    }

    mutating func load(_ load: W3C.WebAssembly.Instruction.Load, _ address: W3C.WebAssembly.Instruction.Address, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        let base = try pop(.i32)
        func signed(_ scalar: Apple.MetalShadingLanguage.Scalar, _ bits: Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression { .convert(.scalar(scalar), [bits]) }
        switch load {
        case .i32Load: try make(.i32, .convert(.int, [bytes(4, base, address)]), &out)
        case .i64Load: try make(.i64, double(base, address), &out)
        case .f32Load: try make(.f32, .bits(.float, bytes(4, base, address)), &out)
        case .f64Load: throw .value(.f64, function: index)
        case .i32Load8S: try make(.i32, .convert(.int, [signed(.char, bytes(1, base, address))]), &out)
        case .i32Load8U: try make(.i32, .convert(.int, [bytes(1, base, address)]), &out)
        case .i32Load16S: try make(.i32, .convert(.int, [signed(.short, bytes(2, base, address))]), &out)
        case .i32Load16U: try make(.i32, .convert(.int, [bytes(2, base, address)]), &out)
        case .i64Load8S: try make(.i64, .convert(.long, [signed(.char, bytes(1, base, address))]), &out)
        case .i64Load8U: try make(.i64, .convert(.long, [bytes(1, base, address)]), &out)
        case .i64Load16S: try make(.i64, .convert(.long, [signed(.short, bytes(2, base, address))]), &out)
        case .i64Load16U: try make(.i64, .convert(.long, [bytes(2, base, address)]), &out)
        case .i64Load32S: try make(.i64, .convert(.long, [signed(.int, bytes(4, base, address))]), &out)
        case .i64Load32U: try make(.i64, .convert(.long, [bytes(4, base, address)]), &out)
        }
    }

    mutating func store(_ store: W3C.WebAssembly.Instruction.Store, _ address: W3C.WebAssembly.Instruction.Address, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        guard let value = top?.value else { throw .malformed(function: index) }
        let number = try pop()
        let base = try pop(.i32)
        func put(_ count: UInt32, _ bits: Apple.MetalShadingLanguage.Expression, _ address: W3C.WebAssembly.Instruction.Address, _ body: inout Self) {
            if count == 4, address.alignment >= 2 {
                out.append(.evaluate(body.call(body.stacked(base) ? .storeStack : .store, [body.at(base, address.offset), bits])))
            } else {
                out += (0..<count).map { place in
                    let byte = place == 0 ? bits : Apple.MetalShadingLanguage.Expression.binary(bits, .right, .uint(8 &* place))
                    return .evaluate(body.call(.storeByte, [body.at(base, address.offset &+ place), byte]))
                }
            }
        }
        let bits = value == .f32 ? Apple.MetalShadingLanguage.Expression.bits(.uint, number) : .convert(.uint, [number])
        switch store {
        case .i32Store, .f32Store, .i64Store32: put(4, bits, address, &self)

        case .i64Store:
            put(4, bits, address, &self)
            let high = Apple.MetalShadingLanguage.Expression.convert(.uint, [.binary(.convert(.ulong, [number]), .right, .uint(32))])
            put(4, high, .init(offset: address.offset &+ 4, alignment: address.alignment), &self)

        case .f64Store: throw .value(.f64, function: index)
        case .i32Store8, .i64Store8: put(1, bits, address, &self)
        case .i32Store16, .i64Store16: put(2, bits, address, &self)
        }
    }

    mutating func fill(_ out: inout [Apple.MetalShadingLanguage.Statement], copying: Bool) throws(Shader.Compiler.Error) {
        let count = try pop(.i32)
        let from = try pop(.i32)
        let to = try pop(.i32)
        made += 1
        let name = Apple.MetalShadingLanguage.Expression.name("t\(made)")
        out.append(.declare(.uint, "t\(made)", .uint(0)))
        func place(_ base: Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression { .binary(.convert(.uint, [base]), .plus, name) }
        if let whole = Self.number(count), whole % 4 == 0, (0...512).contains(whole), copying ? stacked(from) && stacked(to) : Self.number(from) == 0 && stacked(to) {
            let words = (0..<UInt32(whole) / 4).map { $0 * 4 }
            let values = words.map { place -> Apple.MetalShadingLanguage.Expression in
                guard copying else { return .uint(0) }
                made += 1
                out.append(.declare(.uint, "t\(made)", word(from, place)))
                return .name("t\(made)")
            }
            for (place, value) in zip(words, values) { out.append(.evaluate(call(.storeStack, [at(to, place), value]))) }
            return
        }
        var body: [Apple.MetalShadingLanguage.Statement] = []
        if copying {
            let length = Apple.MetalShadingLanguage.Expression.convert(.uint, [count])
            let backwards = Apple.MetalShadingLanguage.Expression.binary(.convert(.uint, [from]), .less, .convert(.uint, [to]))
            let step = Apple.MetalShadingLanguage.Expression.conditional(backwards, .binary(.binary(length, .minus, .uint(1)), .minus, name), name)
            let source = call(.loadByte, [.binary(.convert(.uint, [from]), .plus, step)])
            body.append(.evaluate(call(.storeByte, [.binary(.convert(.uint, [to]), .plus, step), source])))
        } else {
            body.append(.evaluate(call(.storeByte, [place(to), .convert(.uint, [from])])))
        }
        body.append(.assign(name, .binary(name, .plus, .uint(1))))
        out.append(.while(.binary(name, .less, .convert(.uint, [count])), body))
    }
}

extension Shader.Compiler.Body {
    private mutating func integer(_ width: Width, _ sign: Apple.MetalShadingLanguage.Expression.Binary, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        let second = try pop(width.value)
        let first = try pop(width.value)
        if let a = Self.number(first), let b = Self.number(second), let whole = Self.worked(a, sign, b) {
            push(.i32, .convert(.int, [.uint(UInt32(bitPattern: whole))]))
            return
        }
        let worked = Apple.MetalShadingLanguage.Expression.binary(Self.unsigned(first, width.unsigned), sign, Self.unsigned(second, width.unsigned))
        let address =
            stacked(first) != stacked(second) && (sign == .plus || sign == .minus || (sign == .or && (Self.number(first) ?? Self.number(second)) != nil))
        try make(width.value, .convert(width.signed, [worked]), &out)
        if address { stacked.insert("t\(made)") }
    }

    private static func worked(_ first: Int32, _ sign: Apple.MetalShadingLanguage.Expression.Binary, _ second: Int32) -> Int32? {
        switch sign {
        case .plus: first &+ second
        case .minus: first &- second
        case .times: first &* second
        case .and: first & second
        case .or: first | second
        default: nil
        }
    }

    private static func unsigned(_ expression: Apple.MetalShadingLanguage.Expression, _ kind: Apple.MetalShadingLanguage.Kind) -> Apple.MetalShadingLanguage.Expression {
        switch kind {
        case .uint: number(expression).map { .uint(UInt32(bitPattern: $0)) } ?? .convert(kind, [expression])
        case .ulong: wideNumber(expression).map { .ulong($0) } ?? .convert(kind, [expression])
        default: expression
        }
    }

    private static func count(_ expression: Apple.MetalShadingLanguage.Expression, _ mask: UInt32) -> Apple.MetalShadingLanguage.Expression {
        if let bits = number(expression) { return .uint(UInt32(bitPattern: bits) & mask) }
        if let bits = wideNumber(expression) { return .uint(UInt32(truncatingIfNeeded: bits) & mask) }
        return .binary(.convert(.uint, [expression]), .and, .uint(mask))
    }

    private mutating func signed(_ width: Width, _ sign: Apple.MetalShadingLanguage.Expression.Binary, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        let second = try pop(width.value)
        try make(width.value, .binary(try pop(width.value), sign, second), &out)
    }

    private mutating func compare(
        _ value: W3C.WebAssembly.Value,
        as kind: Apple.MetalShadingLanguage.Kind,
        _ sign: Apple.MetalShadingLanguage.Expression.Binary,
        _ out: inout [Apple.MetalShadingLanguage.Statement]
    ) throws(Shader.Compiler.Error) {
        let second = try pop(value)
        let first = try pop(value)
        let compared = Apple.MetalShadingLanguage.Expression.binary(Self.unsigned(first, kind), sign, Self.unsigned(second, kind))
        try make(.i32, .convert(.int, [compared]), &out)
    }

    private mutating func shift(
        _ width: Width,
        _ sign: Apple.MetalShadingLanguage.Expression.Binary,
        as kind: Apple.MetalShadingLanguage.Kind,
        _ out: inout [Apple.MetalShadingLanguage.Statement]
    ) throws(Shader.Compiler.Error) {
        let count = Self.count(try pop(width.value), width.mask)
        let value = try pop(width.value)
        try make(width.value, .convert(width.signed, [.binary(.convert(kind, [value]), sign, count)]), &out)
    }

    private mutating func rotate(_ width: Width, right: Bool, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        let count = Apple.MetalShadingLanguage.Expression.convert(width.unsigned, [try pop(width.value)])
        let value = Apple.MetalShadingLanguage.Expression.convert(width.unsigned, [try pop(width.value)])
        let turned = Apple.MetalShadingLanguage.Expression.call("rotate", [value, right ? .unary(.minus, count) : count])
        try make(width.value, .convert(width.signed, [turned]), &out)
    }

    private mutating func unary(
        _ from: W3C.WebAssembly.Value,
        _ to: W3C.WebAssembly.Value,
        _ out: inout [Apple.MetalShadingLanguage.Statement],
        _ worked: (Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression
    ) throws(Shader.Compiler.Error) {
        try make(to, worked(try pop(from)), &out)
    }

    private mutating func floating(
        _ out: inout [Apple.MetalShadingLanguage.Statement],
        _ worked: (Apple.MetalShadingLanguage.Expression, Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression
    ) throws(Shader.Compiler.Error) {
        let second = try pop(.f32)
        try make(.f32, worked(try pop(.f32), second), &out)
    }

    mutating func numeric(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        switch numeric {
        case .i32Eqz, .i32Eq, .i32Ne, .i32LtS, .i32LtU, .i32GtS, .i32GtU, .i32LeS, .i32LeU, .i32GeS, .i32GeU,
            .i64Eqz, .i64Eq, .i64Ne, .i64LtS, .i64LtU, .i64GtS, .i64GtU, .i64LeS, .i64LeU, .i64GeS, .i64GeU,
            .f32Eq, .f32Ne, .f32Lt, .f32Gt, .f32Le, .f32Ge:
            try comparison(numeric, &out)

        case .i32Clz, .i32Ctz, .i32Popcnt, .i32Add, .i32Sub, .i32Mul, .i32DivS, .i32DivU, .i32RemS, .i32RemU, .i32And, .i32Or, .i32Xor,
            .i32Shl, .i32ShrS, .i32ShrU, .i32Rotl, .i32Rotr:
            try arithmetic(numeric.offset(from: .i32Clz), .narrow, &out)

        case .i64Clz, .i64Ctz, .i64Popcnt, .i64Add, .i64Sub, .i64Mul, .i64DivS, .i64DivU, .i64RemS, .i64RemU, .i64And, .i64Or, .i64Xor,
            .i64Shl, .i64ShrS, .i64ShrU, .i64Rotl, .i64Rotr:
            try arithmetic(numeric.offset(from: .i64Clz), .wide, &out)

        case .f32Abs: try unary(.f32, .f32, &out) { .bits(.float, .binary(.bits(.uint, $0), .and, .uint(0x7FFF_FFFF))) }
        case .f32Neg: try unary(.f32, .f32, &out) { .bits(.float, .binary(.bits(.uint, $0), .xor, .uint(0x8000_0000))) }
        case .f32Ceil: try unary(.f32, .f32, &out) { .call("ceil", [$0]) }
        case .f32Floor: try unary(.f32, .f32, &out) { .call("floor", [$0]) }
        case .f32Trunc: try unary(.f32, .f32, &out) { .call("trunc", [$0]) }
        case .f32Nearest: try unary(.f32, .f32, &out) { .call("rint", [$0]) }
        case .f32Sqrt: try unary(.f32, .f32, &out) { .call("sqrt", [$0]) }
        case .f32Add: try floating(&out) { .binary($0, .plus, $1) }
        case .f32Sub: try floating(&out) { .binary($0, .minus, $1) }
        case .f32Mul: try floating(&out) { .binary($0, .times, $1) }
        case .f32Div: try floating(&out) { .binary($0, .over, $1) }

        case .f32Min:
            use.helpers.insert(.least)
            try floating(&out) { .call(Shader.Compiler.Helper.least.rawValue, [$0, $1]) }

        case .f32Max:
            use.helpers.insert(.most)
            try floating(&out) { .call(Shader.Compiler.Helper.most.rawValue, [$0, $1]) }

        case .f32Copysign: try floating(&out) { .call("copysign", [$0, $1]) }
        default: try conversion(numeric, &out)
        }
    }

    private mutating func comparison(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        switch numeric {
        case .i32Eqz: try unary(.i32, .i32, &out) { .convert(.int, [.binary($0, .equal, .uint(0))]) }
        case .i64Eqz: try unary(.i64, .i32, &out) { .convert(.int, [.binary($0, .equal, .ulong(0))]) }

        default:
            if numeric.offset(from: .f32Eq) >= 0 {
                let sign: Apple.MetalShadingLanguage.Expression.Binary =
                    switch numeric {
                    case .f32Eq: .equal
                    case .f32Ne: .unequal
                    case .f32Lt: .less
                    case .f32Gt: .greater
                    case .f32Le: .atMost
                    default: .atLeast
                    }
                try compare(.f32, as: .float, sign, &out)
            } else {
                let wide = numeric.offset(from: .i64Eqz) > 0
                let place = numeric.offset(from: wide ? .i64Eq : .i32Eq)
                let width = wide ? Width.wide : .narrow
                let unsigned = place > 2 && place % 2 == 1
                let sign: Apple.MetalShadingLanguage.Expression.Binary =
                    switch place {
                    case 0: .equal
                    case 1: .unequal
                    case 2, 3: .less
                    case 4, 5: .greater
                    case 6, 7: .atMost
                    default: .atLeast
                    }
                try compare(width.value, as: unsigned ? width.unsigned : width.signed, sign, &out)
            }
        }
    }

    private mutating func arithmetic(_ place: Int, _ width: Width, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        func counted(_ name: String) -> (Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression {
            { .convert(width.signed, [.call(name, [.convert(width.unsigned, [$0])])]) }
        }
        switch place {
        case 0: try unary(width.value, width.value, &out, counted("clz"))
        case 1: try unary(width.value, width.value, &out, counted("ctz"))
        case 2: try unary(width.value, width.value, &out, counted("popcount"))
        case 3: try integer(width, .plus, &out)
        case 4: try integer(width, .minus, &out)
        case 5: try integer(width, .times, &out)
        case 6: try signed(width, .over, &out)
        case 7: try integer(width, .over, &out)
        case 8: try signed(width, .remainder, &out)
        case 9: try integer(width, .remainder, &out)
        case 10: try integer(width, .and, &out)
        case 11: try integer(width, .or, &out)
        case 12: try integer(width, .xor, &out)
        case 13: try shift(width, .left, as: width.unsigned, &out)
        case 14: try shift(width, .right, as: width.signed, &out)
        case 15: try shift(width, .right, as: width.unsigned, &out)
        case 16: try rotate(width, right: false, &out)
        default: try rotate(width, right: true, &out)
        }
    }

    private mutating func conversion(_ numeric: W3C.WebAssembly.Instruction.Numeric, _ out: inout [Apple.MetalShadingLanguage.Statement]) throws(Shader.Compiler.Error) {
        func through(_ kinds: Apple.MetalShadingLanguage.Kind...) -> (Apple.MetalShadingLanguage.Expression) -> Apple.MetalShadingLanguage.Expression {
            { kinds.reduce($0) { .convert($1, [$0]) } }
        }
        switch numeric {
        case .i32WrapI64: try unary(.i64, .i32, &out, through(.ulong, .uint, .int))
        case .i32TruncF32S: try unary(.f32, .i32, &out, through(.int))
        case .i32TruncF32U: try unary(.f32, .i32, &out, through(.uint, .int))
        case .i64ExtendI32S: try unary(.i32, .i64, &out, through(.long))
        case .i64ExtendI32U: try unary(.i32, .i64, &out, through(.uint, .ulong, .long))
        case .i64TruncF32S: try unary(.f32, .i64, &out, through(.long))
        case .i64TruncF32U: try unary(.f32, .i64, &out, through(.ulong, .long))
        case .f32ConvertI32S: try unary(.i32, .f32, &out, through(.float))
        case .f32ConvertI32U: try unary(.i32, .f32, &out, through(.uint, .float))
        case .f32ConvertI64S: try unary(.i64, .f32, &out, through(.float))
        case .f32ConvertI64U: try unary(.i64, .f32, &out, through(.ulong, .float))
        case .i32ReinterpretF32: try unary(.f32, .i32, &out) { .bits(.int, $0) }
        case .f32ReinterpretI32: try unary(.i32, .f32, &out) { .bits(.float, $0) }
        case .i32Extend8S: try unary(.i32, .i32, &out, through(.scalar(.char), .int))
        case .i32Extend16S: try unary(.i32, .i32, &out, through(.scalar(.short), .int))
        case .i64Extend8S: try unary(.i64, .i64, &out, through(.scalar(.char), .long))
        case .i64Extend16S: try unary(.i64, .i64, &out, through(.scalar(.short), .long))
        case .i64Extend32S: try unary(.i64, .i64, &out, through(.int, .long))
        default: throw .value(.f64, function: index)
        }
    }
}
