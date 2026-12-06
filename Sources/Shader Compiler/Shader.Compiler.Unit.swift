internal import Apple_Metal_Shading_Language
internal import Byte
internal import Shader
internal import W3C_WGSL
internal import W3C_WebAssembly

extension Shader.Compiler {
    /// A module being written.
    struct Unit {
        let module: W3C.WebAssembly.Module
        let entries: [Entry]
        /// The functions written so far, in the order they were reached.
        var written: [Apple.MSL.Function] = []
        /// What each function uses as first written, with all it reaches.
        var surveyed: [Int: Use] = [:]
        var uses: [Key: Use] = [:]
        /// The parameters of each function that number a buffer, which the text hands over as pointers.
        var numbering: [Int: [Int: Access]] = [:]
        /// How many bytes of stack a function and those it calls take.
        var depths: [Key: Int] = [:]
        var reaching: Set<Int> = []
        /// The functions in the order they were written, each after those it calls.
        var order: [Shader.Compiler.Key] = []
        let image: Image

        init(module: W3C.WebAssembly.Module, entries: [Entry]) {
            self.module = module
            self.entries = entries
            image = Image(module)
        }
    }
}

extension Shader.Compiler.Unit {
    static let state = Apple.MSL.Expression.name("s")
    static let stateKind = Apple.MSL.Kind.reference(.structure("Shader_State"), .thread)

    /// The value the stack starts from.
    var top: Int32 {
        guard case .i32(let value)? = module.globals.first?.initial.first else { return 0 }
        return value
    }

    /// Finds what a function and all it reaches use, and which parameters number buffers.
    private mutating func survey(_ index: Int) throws(Shader.Compiler.Error) {
        guard surveyed[index] == nil else { return }
        guard reaching.insert(index).inserted else { throw .recursion(function: index) }
        let imported = module.imported.count
        guard module.functions.indices.contains(index - imported) else { throw .malformed(function: index) }
        let callees = module.functions[index - imported].body.callees.subtracting(0..<imported)
        for callee in callees.sorted() { try survey(callee) }
        var body = Shader.Compiler.Body(module: module, key: .init(index: index), numbering: numbering, surveyed: surveyed)
        body.entry = entries.contains { $0.index == index }
        _ = try body.function()
        numbering[index] = body.numbered
        var use = body.use
        for callee in callees { if let its = surveyed[callee] { use.formUnion(its) } }
        surveyed[index] = use
        reaching.remove(index)
    }

    /// Writes a function and all it reaches, callees first.
    private mutating func reach(_ key: Shader.Compiler.Key) throws(Shader.Compiler.Error) {
        guard uses[key] == nil else { return }
        var body = Shader.Compiler.Body(module: module, key: key, numbering: numbering, surveyed: surveyed)
        body.entry = entries.contains { $0.index == key.index }
        let function = try body.function()
        var use = body.use
        var below = 0
        for callee in body.use.calls.sorted() {
            try reach(callee)
            if let its = uses[callee] { use.formUnion(its) }
            below = max(below, depths[callee] ?? 0)
        }
        uses[key] = use
        depths[key] = below + body.frame
        written.append(function)
        order.append(key)
    }

    /// An entry's function, with the buffers it only reads at places known beforehand.
    func key(_ entry: Shader.Compiler.Entry) -> Shader.Compiler.Key {
        guard entry.kind == .kernel, let use = surveyed[entry.index] else { return .init(index: entry.index) }
        return .init(index: entry.index, constants: use.fixed.subtracting(use.reads).subtracting(use.writes))
    }

    /// How many bytes of stack an entry takes.
    func size(_ entry: Shader.Compiler.Entry) -> Int { ((depths[key(entry)] ?? 0) + 15) & ~15 }

    /// Finds what every entry reaches and uses, and writes each function once.
    mutating func analyse() throws(Shader.Compiler.Error) {
        for entry in entries { try survey(entry.index) }
        for entry in entries { try reach(key(entry)) }
    }

    /// The whole text.
    mutating func source() throws(Shader.Compiler.Error) -> Apple.MSL.Source {
        try analyse()
        var all = Shader.Compiler.Use()
        for use in uses.values { all.formUnion(use) }
        let memory = Shader.Compiler.Memory(top: top, size: entries.lazy.map(size).max() ?? 0, image: image)
        var items: [Apple.MSL.Source.Item] = [.structure(state(all, memory: memory))]
        if !image.words.isEmpty, !all.helpers.isDisjoint(with: Shader.Compiler.Helper.loading) { items.append(image.item) }
        items += Shader.Compiler.Helper.needed(by: all.helpers).map { .function($0.function(memory)) }
        items += written.map { .function($0) }
        for entry in entries {
            let use = uses[key(entry)] ?? .init()
            switch entry.kind {
            case .kernel: items.append(.function(kernel(entry, use, memory)))
            case .function: items.append(.function(try function(entry, use, memory)))
            case .vertex: items += try vertex(entry, use, memory)
            case .fragment: items += try fragment(entry, use, memory)
            }
        }
        return Apple.MSL.Source(items)
    }

    private func state(_ use: Shader.Compiler.Use, memory: Shader.Compiler.Memory) -> Apple.MSL.Structure {
        var members: [Apple.MSL.Structure.Member] = []
        if memory.size > 0 { members.append(.init(.pointer(.uint, .thread), "memory")) }
        members += module.globals.enumerated().map { place, global in
            .init(global.kind.value.metal ?? .uint, "g\(place)")
        }
        members += use.constants.sorted().map { .init(.pointer(.uint, .constant), "c\($0)") }
        members += use.reads.sorted().map { .init(.pointer(.uint, .device, constant: true), "r\($0)") }
        members += use.writes.sorted().map { .init(.pointer(.uint, .device), "w\($0)") }
        if use.lanes { members += [.init(.uint, "lane"), .init(.uint, "lanes")] }
        members += use.locals.keys.sorted().map { .init(.pointer(.uint, .thread), "local\($0)") }
        if use.surface { members.append(.init(.texture(.float), "surface")) }
        members += use.textures.sorted().map { .init(.texture(.float, written: false), "t\($0)") }
        members += use.stores.sorted().map { .init(.texture(.float), "u\($0)") }
        if use.samples { members.append(.init(.sampler, "between")) }
        if use.texel { members.append(.init(.vector(.float, 4), "texel")) }
        if use.position { members.append(.init(.vector(.float, 4), "position")) }
        members += use.handed.merging(use.taken) { first, _ in first }.sorted { $0.key < $1.key }.map { .init(.vector($0.value ? .uint : .float, 4), Self.member($0.key, $0.value).name) }
        members += use.results.sorted().map { .init(.float, "result\($0)") }
        return .init(name: "Shader_State", members: members)
    }

    /// The statements that make a state, with the buffers a kernel is handed.
    private func making(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) -> [Apple.MSL.Statement] {
        var statements: [Apple.MSL.Statement] = [.declare(.structure("Shader_State"), "s", nil)]
        let size = size(entry)
        if size > 0 {
            statements.insert(.array(.uint, "memory", size / 4), at: 0)
            statements.append(.assign(.member(Self.state, "memory"), .name("memory")))
        }
        for (place, global) in module.globals.enumerated() {
            let value: Apple.MSL.Expression
            if place == 0, memory.size > 0 {
                // WHY: The stack begins where the entry's own words end.
                statements.append(.assign(.member(Self.state, "g0"), .convert(.int, [.uint(UInt32(bitPattern: memory.bottom) + UInt32(size))])))
                continue
            }
            switch global.initial.first {
            case .i32(let number): value = .convert(.int, [.uint(UInt32(bitPattern: number))])
            case .i64(let number): value = .convert(.long, [.ulong(UInt64(bitPattern: number))])
            case .f32(let bits): value = .float(bits)
            default: continue
            }
            statements.append(.assign(.member(Self.state, "g\(place)"), value))
        }
        statements += use.constants.sorted().map { .assign(.member(Self.state, "c\($0)"), .name("b\($0)")) }
        statements += use.reads.sorted().map { .assign(.member(Self.state, "r\($0)"), .name("b\($0)")) }
        statements += use.writes.sorted().map { .assign(.member(Self.state, "w\($0)"), .name("b\($0)")) }
        for (number, count) in use.locals.sorted(by: { $0.key < $1.key }) {
            statements.insert(.array(.uint, "local\(number)", Int(count)), at: 0)
            statements.append(.assign(.member(Self.state, "local\(number)"), .name("local\(number)")))
        }
        if use.lanes { statements += ["lane", "lanes"].map { .assign(.member(Self.state, $0), .name($0)) } }
        if use.surface { statements.append(.assign(.member(Self.state, "surface"), .name("surface"))) }
        statements += use.textures.sorted().map { .assign(.member(Self.state, "t\($0)"), .name("t\($0)")) }
        statements += use.stores.sorted().map { .assign(.member(Self.state, "u\($0)"), .name("u\($0)")) }
        if use.samples { statements.append(.assign(.member(Self.state, "between"), .name("between"))) }
        return statements
    }

    /// A vector one stage hands the next at a place: of `float`, or of `uint` where it is not interpolated.
    private static func member(_ place: Int32, _ flat: Bool) -> Apple.MSL.Structure.Member {
        .init(.vector(flat ? .uint : .float, 4), flat ? "f\(place)" : "v\(place)", at: .place(Int(place), flat: flat))
    }

    /// The buffers, textures and sampler an entry is handed. Texture 0 is the surface a kernel writes, so the
    /// texture bound at a number is one further.
    private func bound(_ use: Shader.Compiler.Use) -> [Apple.MSL.Function.Parameter] {
        var parameters: [Apple.MSL.Function.Parameter] = use.reads.union(use.writes).union(use.constants).sorted().map { index in
            let kind: Apple.MSL.Kind =
                use.constants.contains(index) ? .pointer(.uint, .constant) : .pointer(.uint, .device, constant: !use.writes.contains(index))
            return .init(kind, "b\(index)", .buffer(Int(index)))
        }
        parameters += use.textures.sorted().map { .init(.texture(.float, written: false), "t\($0)", .texture(Int($0) + 1)) }
        parameters += use.stores.sorted().map { .init(.texture(.float), "u\($0)", .texture(Int($0) + 1)) }
        if use.samples { parameters.append(.init(.sampler, "between", .sampler(0))) }
        return parameters
    }

    /// A vertex stage: the structure it gives, and its function.
    private func vertex(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> [Apple.MSL.Source.Item] {
        guard use.position, use.writes.isEmpty, use.stores.isEmpty, !use.surface, !use.lanes else { throw .stage(entry: entry.exported) }
        let name = "Shader_Handed_\(entry.name)"
        let places = use.handed.sorted { $0.key < $1.key }.map(Self.member)
        let structure = Apple.MSL.Structure(name: name, members: [.init(.vector(.float, 4), "position", at: .position)] + places)
        let parameters = [Apple.MSL.Function.Parameter(.uint, "corner", .vertexID), .init(.uint, "instance", .instanceID)] + bound(use)
        let call = Apple.MSL.Expression.call(key(entry).name, [Self.state, .convert(.int, [.name("corner")]), .convert(.int, [.name("instance")])])
        var body = making(entry, use, memory) + [.evaluate(call), .declare(.structure(name), "handed", nil)]
        body += (["position"] + places.map(\.name)).map { .assign(.member(.name("handed"), $0), .member(Self.state, $0)) }
        body.append(.return(.name("handed")))
        return [.structure(structure), .function(.init(role: .vertex, result: .structure(name), name: "vertex_\(entry.name)", parameters: parameters, body: body))]
    }

    /// A fragment stage: the structure it takes, and its function.
    private func fragment(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> [Apple.MSL.Source.Item] {
        guard use.results == [0, 1, 2, 3], use.writes.isEmpty, use.stores.isEmpty, !use.surface, !use.lanes else { throw .stage(entry: entry.exported) }
        let name = "Shader_Taken_\(entry.name)"
        let places = use.taken.sorted { $0.key < $1.key }.map(Self.member)
        let structure = Apple.MSL.Structure(name: name, members: [.init(.vector(.float, 4), "position", at: .position)] + places)
        let parameters = [Apple.MSL.Function.Parameter(.structure(name), "taken", .stageIn)] + bound(use)
        let at = Apple.MSL.Expression.member(.name("taken"), "position")
        let call = Apple.MSL.Expression.call(key(entry).name, [Self.state, .member(at, "x"), .member(at, "y")])
        var body = making(entry, use, memory)
        body += places.map { .assign(.member(Self.state, $0.name), .member(.name("taken"), $0.name)) }
        body += [.evaluate(call), .return(.convert(.vector(.float, 4), (0..<4).map { .member(Self.state, "result\($0)") }))]
        return [.structure(structure), .function(.init(role: .fragment, result: .vector(.float, 4), name: "fragment_\(entry.name)", parameters: parameters, body: body))]
    }

    private func kernel(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) -> Apple.MSL.Function {
        var parameters = bound(use) + [.init(.vector(.uint, 2), "id", .threadPositionInGrid)]
        if use.surface { parameters.append(.init(.texture(.float), "surface", .texture(0))) }
        if use.lanes {
            parameters += [.init(.uint, "lane", .threadIndexInSimdgroup), .init(.uint, "lanes", .threadsPerSimdgroup)]
        }
        let call = Apple.MSL.Expression.call(
            key(entry).name,
            [Self.state, .convert(.int, [.member(.name("id"), "x")]), .convert(.int, [.member(.name("id"), "y")])]
        )
        return .init(role: .kernel, result: .void, name: entry.name, parameters: parameters, body: making(entry, use, memory) + [.evaluate(call)])
    }

    private func function(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> Apple.MSL.Function {
        guard let signature = module.signature(of: Ordinal(UInt(entry.index))), use.reads.isEmpty, use.writes.isEmpty, !use.lanes, !use.surface,
            use.textures.isEmpty, use.stores.isEmpty, !use.position, use.handed.isEmpty, use.taken.isEmpty
        else {
            throw .signature(entry: entry.name)
        }
        var parameters: [Apple.MSL.Function.Parameter] = []
        parameters.reserveCapacity(signature.parameters.count)
        for (place, value) in signature.parameters.enumerated() {
            guard let kind = value.metal else { throw .value(value, function: entry.index) }
            parameters.append(.init(kind, "p\(place)"))
        }
        let call = Apple.MSL.Expression.call(key(entry).name, [Self.state] + parameters.map { .name($0.name) })
        let results = use.results.sorted()
        if results.isEmpty {
            let kind = signature.results.first.flatMap(\.metal) ?? .void
            let last: Apple.MSL.Statement = kind == .void ? .evaluate(call) : .return(call)
            return .init(role: .inline, result: kind, name: entry.name, parameters: parameters, body: making(entry, use, memory) + [last])
        }
        guard signature.results.isEmpty, (2...4).contains(results.count), results == Array(0..<Int32(results.count)) else {
            throw .signature(entry: entry.name)
        }
        let kind = Apple.MSL.Kind.vector(.float, results.count)
        let given = Apple.MSL.Expression.convert(kind, results.map { .member(Self.state, "result\($0)") })
        return .init(
            role: .inline,
            result: kind,
            name: entry.name,
            parameters: parameters,
            body: making(entry, use, memory) + [.evaluate(call), .return(given)]
        )
    }
}

extension W3C.WebAssembly.Value {
    /// The type that holds such a value, or nil where there is none.
    var metal: Apple.MSL.Kind? {
        switch self {
        case .i32: .int
        case .i64: .long
        case .f32: .float
        default: nil
        }
    }
}

extension Shader.Compiler.Unit {

    /// Each kernel's text in WGSL, by its name.
    mutating func wgsl() throws(Shader.Compiler.Error) -> [String: W3C.WGSL.Source] {
        try analyse()
        var texts: [String: W3C.WGSL.Source] = [:]
        for entry in entries {
            guard entry.kind != .function else { throw .signature(entry: entry.name) }
            texts[entry.draws ? entry.exported : entry.name] = try wgsl(entry)
        }
        return texts
    }

    /// The functions a key reaches, itself with them.
    private func reached(from root: Shader.Compiler.Key) -> Set<Shader.Compiler.Key> {
        var reached: Set<Shader.Compiler.Key> = []
        var waiting = [root]
        while let key = waiting.popLast() {
            guard reached.insert(key).inserted else { continue }
            waiting += uses[key]?.calls ?? []
        }
        return reached
    }

    private func wgsl(_ entry: Shader.Compiler.Entry) throws(Shader.Compiler.Error) -> W3C.WGSL.Source {
        let root = key(entry)
        let reached = reached(from: root)
        // WHY: A kernel's stack ends where the module's begins, and is as deep as the kernel's calls go.
        let memory = Shader.Compiler.Memory(top: top, size: size(entry), image: image)
        var functions: [W3C.WGSL.Function] = []
        var helpers: Set<Shader.Compiler.WGSL.Helper> = []
        var arrays: [Int32: Int32] = [:]
        var surface = false
        var bytes = false
        // WHY: A kernel that stores single bytes in a buffer is written again with `heap` atomic.
        for atomic in [false, true] {
            functions = []
            functions.reserveCapacity(order.count)
            helpers = []
            arrays = [:]
            surface = false
            bytes = false
            for key in order where reached.contains(key) {
                var body = Shader.Compiler.WGSL.Body(module: module, key: key, numbering: numbering, surveyed: surveyed)
                body.entry = key.index == entry.index
                body.atomic = atomic
                body.stage = entry.draws ? entry.exported : nil
                functions.append(try body.function())
                helpers.formUnion(body.helpers)
                arrays.merge(body.arrays, uniquingKeysWith: max)
                surface = surface || body.surface
                bytes = bytes || body.bytes
            }
            if !bytes || atomic { break }
        }
        let needed = Shader.Compiler.WGSL.Helper.needed(by: helpers)
        var items: [W3C.WGSL.Source.Item] = [
            .structure(.init(name: "Shader_Dispatch", members: [.init(.vector(.u32, 4), "grid"), .init(.array(.vector(.u32, 4), Shader.Compiler.WGSL.buffers / 4), "bases")])),
            .variable(.storage(written: !entry.draws), .array(bytes ? .atomic(.u32) : .u32, nil), Shader.Compiler.WGSL.heap, binding: .init(group: 0, binding: 0)),
            .variable(.uniform, .structure("Shader_Dispatch"), Shader.Compiler.WGSL.dispatch, binding: .init(group: 0, binding: 1)),
        ]
        if !image.words.isEmpty, needed.contains(where: Shader.Compiler.WGSL.Helper.loading.contains) {
            items.append(.variable(.storage(written: false), .array(.u32, nil), Shader.Compiler.WGSL.image, binding: .init(group: 0, binding: 2)))
        }
        if surface { items.append(.variable(nil, .storageTexture("rgba8unorm"), Shader.Compiler.WGSL.surface, binding: .init(group: 0, binding: 3))) }
        let use = uses[root] ?? .init()
        guard use.textures.isDisjoint(with: use.stores) else { throw .constant(function: entry.index) }
        if use.samples { items.append(.variable(nil, .sampler, Shader.Compiler.WGSL.sampler, binding: .init(group: 0, binding: 4))) }
        for number in use.textures.union(use.stores).sorted() {
            let kind: W3C.WGSL.Kind = use.stores.contains(number) ? .storageTexture("rgba16float") : .texture
            items.append(.variable(nil, kind, Shader.Compiler.WGSL.texture(number), binding: .init(group: Ordinal(UInt(1)), binding: Ordinal(UInt(Int(number))))))
        }
        if use.texel { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.texel)) }
        if use.position { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.position)) }
        if !use.results.isEmpty { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.color)) }
        for (place, flat) in use.handed.merging(use.taken, uniquingKeysWith: { first, _ in first }).sorted(by: { $0.key < $1.key }) {
            items.append(.variable(.private, .vector(flat ? .u32 : .f32, 4), Shader.Compiler.WGSL.handed(place, flat: flat)))
        }
        if memory.size > 0 { items.append(.variable(.private, .array(.u32, memory.size / 4), "shader_memory")) }
        for (place, global) in module.globals.enumerated() {
            let value = global.kind.value
            guard value == .i32 || value == .i64 || value == .f32 else { continue }
            items.append(.variable(.private, value == .i32 ? .i32 : value == .i64 ? Shader.Compiler.WGSL.wide : .f32, "shader_g\(place)"))
        }
        for (number, count) in arrays.sorted(by: { $0.key < $1.key }) {
            items.append(.variable(.private, .array(.u32, Int(count)), "shader_local\(number)"))
        }
        items += needed.map { .function($0.function(memory)) }
        items += functions.map { .function($0) }
        switch entry.kind {
        case .vertex: items += try vertex(entry, root, use, memory)
        case .fragment: items.append(.function(try fragment(entry, root, use, memory)))
        default: items.append(.function(kernel(entry, root, memory, lanes: use.lanes)))
        }
        return W3C.WGSL.Source(items)
    }

    /// The globals' first values.
    private func starting(_ memory: Shader.Compiler.Memory) -> [W3C.WGSL.Statement] {
        var body: [W3C.WGSL.Statement] = []
        body.reserveCapacity(module.globals.count)
        for (place, global) in module.globals.enumerated() {
            let value: W3C.WGSL.Expression
            if place == 0, memory.size > 0 {
                // WHY: The stack begins where the entry's own words end.
                value = .i32(Int32(bitPattern: UInt32(bitPattern: memory.bottom) &+ UInt32(memory.size)))
            } else {
                switch global.initial.first {
                case .i32(let number): value = .i32(number)
                case .i64(let number): value = Shader.Compiler.WGSL.wide(UInt64(bitPattern: number))
                case .f32(let bits): value = .f32(bits)
                default: continue
                }
            }
            body.append(.assign(.name("shader_g\(place)"), value))
        }
        return body
    }

    /// A vertex stage's entry point, and the structure it gives: the position, and what it hands on at each place.
    private func vertex(
        _ entry: Shader.Compiler.Entry,
        _ root: Shader.Compiler.Key,
        _ use: Shader.Compiler.Use,
        _ memory: Shader.Compiler.Memory
    ) throws(Shader.Compiler.Error) -> [W3C.WGSL.Source.Item] {
        guard use.position, !use.lanes else { throw .stage(entry: entry.exported) }
        let places = use.handed.sorted { $0.key < $1.key }
        var members = [W3C.WGSL.Structure.Member(.vector(.f32, 4), "position", at: .builtin(.position))]
        members += places.map { .init(.vector($0.value ? .u32 : .f32, 4), $0.value ? "f\($0.key)" : "v\($0.key)", at: .location(Int($0.key), flat: $0.value)) }
        let given = [W3C.WGSL.Expression.name(Shader.Compiler.WGSL.position)] + places.map { .name(Shader.Compiler.WGSL.handed($0.key, flat: $0.value)) }
        let body =
            starting(memory) + [
                .call(root.name, [.construct(.i32, [.name("corner")]), .construct(.i32, [.name("instance")])]),
                .return(.construct(.structure("Shader_Handed"), given)),
            ]
        let function = W3C.WGSL.Function(
            stage: .vertex,
            result: .structure("Shader_Handed"),
            name: entry.exported,
            parameters: [.init(.u32, "corner", .vertexIndex), .init(.u32, "instance", .instanceIndex)],
            body: body
        )
        return [.structure(.init(name: "Shader_Handed", members: members)), .function(function)]
    }

    /// A fragment stage's entry point: the pixel's middle, what was handed on at each place, and the colour given.
    private func fragment(
        _ entry: Shader.Compiler.Entry,
        _ root: Shader.Compiler.Key,
        _ use: Shader.Compiler.Use,
        _ memory: Shader.Compiler.Memory
    ) throws(Shader.Compiler.Error) -> W3C.WGSL.Function {
        guard use.results == [0, 1, 2, 3], !use.lanes else { throw .stage(entry: entry.exported) }
        let places = use.taken.sorted { $0.key < $1.key }
        var parameters = [W3C.WGSL.Function.Parameter(.vector(.f32, 4), "at", .position)]
        parameters += places.map { .init(.vector($0.value ? .u32 : .f32, 4), $0.value ? "f\($0.key)" : "v\($0.key)", at: .location(Int($0.key), flat: $0.value)) }
        var body = starting(memory)
        body += places.map { .assign(.name(Shader.Compiler.WGSL.handed($0.key, flat: $0.value)), .name($0.value ? "f\($0.key)" : "v\($0.key)")) }
        body += [.call(root.name, [.member(.name("at"), "x"), .member(.name("at"), "y")]), .return(.name(Shader.Compiler.WGSL.color))]
        return .init(stage: .fragment, result: .vector(.f32, 4), given: .location(0), name: entry.exported, parameters: parameters, body: body)
    }

    /// The entry point: the grid's place, the globals' first values, and the call.
    private func kernel(_ entry: Shader.Compiler.Entry, _ root: Shader.Compiler.Key, _ memory: Shader.Compiler.Memory, lanes: Bool) -> W3C.WGSL.Function {
        let id = W3C.WGSL.Expression.name("id")
        let grid = W3C.WGSL.Expression.member(.name(Shader.Compiler.WGSL.dispatch), "grid")
        let outside = W3C.WGSL.Expression.binary(
            .binary(.member(id, "x"), .atLeast, .member(grid, "x")),
            .either,
            .binary(.member(id, "y"), .atLeast, .member(grid, "y"))
        )
        var body: [W3C.WGSL.Statement] = [.if(outside, [.return(nil)])]
        // WHY: A kernel's lanes are one, so a kernel that tells its lanes apart does a row's work in its first place alone.
        if lanes { body.append(.if(.binary(.member(id, "x"), .unequal, .u32(0)), [.return(nil)])) }
        body += starting(memory)
        body.append(.call(root.name, [.construct(.i32, [.member(id, "x")]), .construct(.i32, [.member(id, "y")])]))
        return .init(compute: [64, 1, 1], name: entry.name, parameters: [.init(.vector(.u32, 3), "id", .globalInvocationID)], body: body)
    }
}
