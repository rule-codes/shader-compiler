internal import Apple_Metal_Shading_Language
internal import Byte
internal import Shader
internal import W3C_WGSL
internal import W3C_WebAssembly

extension Shader.Compiler {
    struct Unit {
        let module: W3C.WebAssembly.Module
        let entries: [Entry]
        var written: [Apple.MetalShadingLanguage.Function] = []
        var surveyed: [Int: Use] = [:]
        var uses: [Key: Use] = [:]
        var numbering: [Int: [Int: Access]] = [:]
        var unread: [Int: Set<Int>] = [:]
        var reaching: Set<Int> = []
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
    static let state = Apple.MetalShadingLanguage.Expression.name("s")
    static let stateKind = Apple.MetalShadingLanguage.Kind.reference(.structure("Shader_State"), .thread)

    var top: Int32 {
        guard case .i32(let value)? = module.globals.first?.initial.first else { return 0 }
        return value
    }

    private mutating func survey(_ index: Int) throws(Shader.Compiler.Error) {
        guard surveyed[index] == nil else { return }
        guard reaching.insert(index).inserted else { throw .recursion(function: index) }
        guard let function = module.function(at: index) else { throw .malformed(function: index) }
        let callees = function.body.callees.subtracting(0..<module.imported.count)
        for callee in callees.sorted() { try survey(callee) }
        var body = Shader.Compiler.Body(module: module, key: .init(index: index), numbering: numbering, unread: unread, surveyed: surveyed)
        body.entry = entries.contains { $0.index == index }
        _ = try body.function()
        numbering[index] = body.numbered
        unread[index] = Set((module.signature(at: index)?.parameters ?? []).indices.filter { body.reads[$0, default: 0] == 0 })
        var use = body.use
        for callee in callees { if let its = surveyed[callee] { use.formUnion(its) } }
        surveyed[index] = use
    }

    private mutating func reach(_ key: Shader.Compiler.Key) throws(Shader.Compiler.Error) -> Shader.Compiler.Use {
        if let use = uses[key] { return use }
        var body = Shader.Compiler.Body(module: module, key: key, numbering: numbering, unread: unread, surveyed: surveyed)
        body.entry = entries.contains { $0.index == key.index }
        let function = try body.function()
        var use = body.use
        var below: Int32 = 0
        for callee in body.use.calls.sorted() {
            let its = try reach(callee)
            use.formUnion(its)
            below = max(below, its.depth)
        }
        let (depth, over) = below.addingReportingOverflow(body.frame)
        guard !over, depth <= Shader.Compiler.Memory.deepest else { throw .malformed(function: key.index) }
        use.depth = depth
        uses[key] = use
        written.append(function)
        order.append(key)
        return use
    }

    func key(_ entry: Shader.Compiler.Entry) -> Shader.Compiler.Key {
        guard entry.kind == .kernel, let use = surveyed[entry.index] else { return .init(index: entry.index) }
        return .init(index: entry.index, constants: use.fixed.subtracting(use.reads).subtracting(use.writes))
    }

    mutating func analyse() throws(Shader.Compiler.Error) -> [(entry: Shader.Compiler.Entry, use: Shader.Compiler.Use)] {
        for entry in entries { try survey(entry.index) }
        var analysed: [(entry: Shader.Compiler.Entry, use: Shader.Compiler.Use)] = []
        analysed.reserveCapacity(entries.count)
        for entry in entries { analysed.append((entry, try reach(key(entry)))) }
        return analysed
    }

    mutating func source() throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Source {
        let analysed = try analyse()
        var all = Shader.Compiler.Use()
        for use in uses.values { all.formUnion(use) }
        let memory = Shader.Compiler.Memory(top: top, size: analysed.lazy.map({ $0.use.size }).reduce(0, max), image: image)
        var items: [Apple.MetalShadingLanguage.Source.Item] = [.structure(state(all, memory: memory))]
        if !image.words.isEmpty, !all.helpers.isDisjoint(with: Shader.Compiler.Helper.loading) { items.append(image.item) }
        items += Shader.Compiler.Helper.needed(by: all.helpers).map { .function($0.function(memory)) }
        items += written.map { .function($0) }
        for (entry, use) in analysed {
            switch entry.kind {
            case .kernel: items.append(.function(kernel(entry, use, memory)))
            case .function: items.append(.function(try function(entry, use, memory)))
            case .vertex: items += try vertex(entry, use, memory)
            case .fragment: items += try fragment(entry, use, memory)
            }
        }
        return Apple.MetalShadingLanguage.Source(items)
    }

    private func state(_ use: Shader.Compiler.Use, memory: Shader.Compiler.Memory) -> Apple.MetalShadingLanguage.Structure {
        var members: [Apple.MetalShadingLanguage.Structure.Member] = []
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

    private func making(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) -> [Apple.MetalShadingLanguage.Statement] {
        var statements: [Apple.MetalShadingLanguage.Statement] = [.declare(.structure("Shader_State"), "s", nil)]
        let size = use.size
        if size > 0 {
            statements.insert(.array(.uint, "memory", Int(size / 4)), at: 0)
            statements.append(.assign(.member(Self.state, "memory"), .name("memory")))
        }
        for (place, global) in module.globals.enumerated() {
            let value: Apple.MetalShadingLanguage.Expression
            if place == 0, memory.size > 0 {
                statements.append(.assign(.member(Self.state, "g0"), .convert(.int, [.uint(UInt32(bitPattern: memory.bottom) &+ size)])))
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

    private static func member(_ place: Int32, _ flat: Bool) -> Apple.MetalShadingLanguage.Structure.Member {
        .init(.vector(flat ? .uint : .float, 4), flat ? "f\(place)" : "v\(place)", at: .place(Int(place), flat: flat))
    }

    private func bound(_ use: Shader.Compiler.Use) -> [Apple.MetalShadingLanguage.Function.Parameter] {
        var parameters: [Apple.MetalShadingLanguage.Function.Parameter] = use.reads.union(use.writes).union(use.constants).sorted().map { index in
            let kind: Apple.MetalShadingLanguage.Kind =
                use.constants.contains(index) ? .pointer(.uint, .constant) : .pointer(.uint, .device, constant: !use.writes.contains(index))
            return .init(kind, "b\(index)", .buffer(Int(index)))
        }
        parameters += use.textures.sorted().map { .init(.texture(.float, written: false), "t\($0)", .texture(Int($0) + 1)) }
        parameters += use.stores.sorted().map { .init(.texture(.float), "u\($0)", .texture(Int($0) + 1)) }
        if use.samples { parameters.append(.init(.sampler, "between", .sampler(0))) }
        return parameters
    }

    private func vertex(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> [Apple.MetalShadingLanguage.Source.Item] {
        guard use.position, use.writes.isEmpty, use.stores.isEmpty, !use.surface, !use.lanes else { throw .stage(entry: entry.exported) }
        let name = "Shader_Handed_\(entry.name)"
        let places = use.handed.sorted { $0.key < $1.key }.map(Self.member)
        let structure = Apple.MetalShadingLanguage.Structure(name: name, members: [.init(.vector(.float, 4), "position", at: .position)] + places)
        let parameters = [Apple.MetalShadingLanguage.Function.Parameter(.uint, "corner", .vertexID), .init(.uint, "instance", .instanceID)] + bound(use)
        let call = Apple.MetalShadingLanguage.Expression.call(key(entry).name, [Self.state, .convert(.int, [.name("corner")]), .convert(.int, [.name("instance")])])
        var body = making(entry, use, memory) + [.evaluate(call), .declare(.structure(name), "handed", nil)]
        body += (["position"] + places.map({ $0.name })).map { .assign(.member(.name("handed"), $0), .member(Self.state, $0)) }
        body.append(.return(.name("handed")))
        return [.structure(structure), .function(.init(role: .vertex, result: .structure(name), name: "vertex_\(entry.name)", parameters: parameters, body: body))]
    }

    private func fragment(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> [Apple.MetalShadingLanguage.Source.Item] {
        guard use.results == [0, 1, 2, 3], use.writes.isEmpty, use.stores.isEmpty, !use.surface, !use.lanes else { throw .stage(entry: entry.exported) }
        let name = "Shader_Taken_\(entry.name)"
        let places = use.taken.sorted { $0.key < $1.key }.map(Self.member)
        let structure = Apple.MetalShadingLanguage.Structure(name: name, members: [.init(.vector(.float, 4), "position", at: .position)] + places)
        let parameters = [Apple.MetalShadingLanguage.Function.Parameter(.structure(name), "taken", .stageIn)] + bound(use)
        let at = Apple.MetalShadingLanguage.Expression.member(.name("taken"), "position")
        let call = Apple.MetalShadingLanguage.Expression.call(key(entry).name, [Self.state, .member(at, "x"), .member(at, "y")])
        var body = making(entry, use, memory)
        body += places.map { .assign(.member(Self.state, $0.name), .member(.name("taken"), $0.name)) }
        body += [.evaluate(call), .return(.convert(.vector(.float, 4), (0..<4).map { .member(Self.state, "result\($0)") }))]
        return [.structure(structure), .function(.init(role: .fragment, result: .vector(.float, 4), name: "fragment_\(entry.name)", parameters: parameters, body: body))]
    }

    private func kernel(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) -> Apple.MetalShadingLanguage.Function {
        var parameters = bound(use) + [.init(.vector(.uint, 2), "id", .threadPositionInGrid)]
        if use.surface { parameters.append(.init(.texture(.float), "surface", .texture(0))) }
        if use.lanes {
            parameters += [.init(.uint, "lane", .threadIndexInSimdgroup), .init(.uint, "lanes", .threadsPerSimdgroup)]
        }
        let call = Apple.MetalShadingLanguage.Expression.call(
            key(entry).name,
            [Self.state, .convert(.int, [.member(.name("id"), "x")]), .convert(.int, [.member(.name("id"), "y")])]
        )
        return .init(role: .kernel, result: .void, name: entry.name, parameters: parameters, body: making(entry, use, memory) + [.evaluate(call)])
    }

    private func function(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use, _ memory: Shader.Compiler.Memory) throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Function {
        guard let signature = module.signature(at: entry.index), use.reads.isEmpty, use.writes.isEmpty, !use.lanes, !use.surface,
            use.textures.isEmpty, use.stores.isEmpty, !use.position, use.handed.isEmpty, use.taken.isEmpty
        else {
            throw .signature(entry: entry.name)
        }
        var parameters: [Apple.MetalShadingLanguage.Function.Parameter] = []
        parameters.reserveCapacity(signature.parameters.count)
        for (place, value) in signature.parameters.enumerated() {
            parameters.append(.init(try value.metal(in: entry.index), "p\(place)"))
        }
        let call = Apple.MetalShadingLanguage.Expression.call(key(entry).name, [Self.state] + parameters.map { .name($0.name) })
        let results = use.results.sorted()
        if results.isEmpty {
            let kind = signature.results.first.flatMap({ $0.metal }) ?? .void
            let last: Apple.MetalShadingLanguage.Statement = kind == .void ? .evaluate(call) : .return(call)
            return .init(role: .inline, result: kind, name: entry.name, parameters: parameters, body: making(entry, use, memory) + [last])
        }
        guard signature.results.isEmpty, (2...4).contains(results.count), results == Array(0..<Int32(results.count)) else {
            throw .signature(entry: entry.name)
        }
        let kind = Apple.MetalShadingLanguage.Kind.vector(.float, results.count)
        let given = Apple.MetalShadingLanguage.Expression.convert(kind, results.map { .member(Self.state, "result\($0)") })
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
    var metal: Apple.MetalShadingLanguage.Kind? {
        switch self {
        case .i32: .int
        case .i64: .long
        case .f32: .float
        default: nil
        }
    }

    func metal(in function: Int) throws(Shader.Compiler.Error) -> Apple.MetalShadingLanguage.Kind {
        guard let metal else { throw .value(self, function: function) }
        return metal
    }
}

extension Shader.Compiler.Unit {

    mutating func wgsl() throws(Shader.Compiler.Error) -> [String: W3C.WGSL.Source] {
        var texts: [String: W3C.WGSL.Source] = [:]
        for (entry, use) in try analyse() {
            guard entry.kind != .function else { throw .signature(entry: entry.name) }
            texts[entry.draws ? entry.exported : entry.name] = try wgsl(entry, use)
        }
        return texts
    }

    private func reached(from root: Shader.Compiler.Key) -> Set<Shader.Compiler.Key> {
        var reached: Set<Shader.Compiler.Key> = []
        var waiting = [root]
        while let key = waiting.popLast() {
            guard reached.insert(key).inserted else { continue }
            if let use = uses[key] { waiting += use.calls }
        }
        return reached
    }

    private func wgsl(_ entry: Shader.Compiler.Entry, _ use: Shader.Compiler.Use) throws(Shader.Compiler.Error) -> W3C.WGSL.Source {
        let root = key(entry)
        let reached = reached(from: root)
        let memory = Shader.Compiler.Memory(top: top, size: use.size, image: image)
        var functions: [W3C.WGSL.Function] = []
        var helpers: Set<Shader.Compiler.WGSL.Helper> = []
        var arrays: [Int32: Int32] = [:]
        var surface = false
        var bytes = false
        for atomic in [false, true] {
            functions = []
            functions.reserveCapacity(order.count)
            helpers = []
            arrays = [:]
            surface = false
            bytes = false
            for key in order where reached.contains(key) {
                var body = Shader.Compiler.WGSL.Body(module: module, key: key, numbering: numbering, unread: unread, surveyed: surveyed)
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
            .structure(.init(name: "Shader_Dispatch", members: [.init(.vector(.u32, 4), "grid"), .init(.array(.vector(.u32, 4), Int(Shader.Compiler.WGSL.buffers / 4)), "bases")])),
            .variable(.storage(written: !entry.draws), .array(bytes ? .atomic(.u32) : .u32, nil), Shader.Compiler.WGSL.heap, binding: .init(group: 0, binding: 0)),
            .variable(.uniform, .structure("Shader_Dispatch"), Shader.Compiler.WGSL.dispatch, binding: .init(group: 0, binding: 1)),
        ]
        if !image.words.isEmpty, needed.contains(where: Shader.Compiler.WGSL.Helper.loading.contains) {
            items.append(.variable(.storage(written: false), .array(.u32, nil), Shader.Compiler.WGSL.image, binding: .init(group: 0, binding: 2)))
        }
        if surface { items.append(.variable(nil, .storageTexture("rgba8unorm"), Shader.Compiler.WGSL.surface, binding: .init(group: 0, binding: 3))) }
        guard use.textures.isDisjoint(with: use.stores) else { throw .constant(function: entry.index) }
        if use.samples { items.append(.variable(nil, .sampler, Shader.Compiler.WGSL.sampler, binding: .init(group: 0, binding: 4))) }
        let textures = use.textures.union(use.stores)
        for number in 0..<Shader.Compiler.WGSL.textures where textures.contains(Int32(bitPattern: number)) {
            let kind: W3C.WGSL.Kind = use.stores.contains(Int32(bitPattern: number)) ? .storageTexture("rgba16float") : .texture
            items.append(.variable(nil, kind, Shader.Compiler.WGSL.texture(Int32(bitPattern: number)), binding: .init(group: Ordinal(UInt(1)), binding: Ordinal(UInt(number)))))
        }
        if use.texel { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.texel)) }
        if use.position { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.position)) }
        if !use.results.isEmpty { items.append(.variable(.private, .vector(.f32, 4), Shader.Compiler.WGSL.color)) }
        var places = use.taken
        for (place, flat) in use.handed { places[place] = flat }
        for (place, flat) in places.sorted(by: { $0.key < $1.key }) {
            items.append(.variable(.private, .vector(flat ? .u32 : .f32, 4), Shader.Compiler.WGSL.handed(place, flat: flat)))
        }
        if memory.size > 0 { items.append(.variable(.private, .array(.u32, Int(memory.size / 4)), "shader_memory")) }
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

    private func starting(_ memory: Shader.Compiler.Memory) -> [W3C.WGSL.Statement] {
        var body: [W3C.WGSL.Statement] = []
        body.reserveCapacity(module.globals.count)
        for (place, global) in module.globals.enumerated() {
            let value: W3C.WGSL.Expression
            if place == 0, memory.size > 0 {
                value = .i32(Int32(bitPattern: UInt32(bitPattern: memory.bottom) &+ memory.size))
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

    private func kernel(_ entry: Shader.Compiler.Entry, _ root: Shader.Compiler.Key, _ memory: Shader.Compiler.Memory, lanes: Bool) -> W3C.WGSL.Function {
        let id = W3C.WGSL.Expression.name("id")
        let grid = W3C.WGSL.Expression.member(.name(Shader.Compiler.WGSL.dispatch), "grid")
        let outside = W3C.WGSL.Expression.binary(
            .binary(.member(id, "x"), .atLeast, .member(grid, "x")),
            .either,
            .binary(.member(id, "y"), .atLeast, .member(grid, "y"))
        )
        var body: [W3C.WGSL.Statement] = [.if(outside, [.return(nil)])]
        if lanes { body.append(.if(.binary(.member(id, "x"), .unequal, .u32(0)), [.return(nil)])) }
        body += starting(memory)
        body.append(.call(root.name, [.construct(.i32, [.member(id, "x")]), .construct(.i32, [.member(id, "y")])]))
        return .init(compute: [64, 1, 1], name: entry.name, parameters: [.init(.vector(.u32, 3), "id", .globalInvocationID)], body: body)
    }
}
