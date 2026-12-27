internal import Shader

extension Shader.Compiler {
    struct Use {
        var reads: Set<Int32> = []
        var writes: Set<Int32> = []
        var fixed: Set<Int32> = []
        var constants: Set<Int32> = []
        var results: Set<Int32> = []
        var lanes = false
        var locals: [Int32: Int32] = [:]
        var surface = false
        var textures: Set<Int32> = []
        var stores: Set<Int32> = []
        var samples = false
        var texel = false
        var position = false
        var handed: [Int32: Bool] = [:]
        var taken: [Int32: Bool] = [:]
        var calls: Set<Key> = []
        var helpers: Set<Helper> = []
        var depth: Int32 = 0
    }
}

extension Shader.Compiler.Use {
    var size: UInt32 { (UInt32(bitPattern: depth) &+ 15) & ~15 }

    mutating func formUnion(_ other: Self) {
        reads.formUnion(other.reads)
        writes.formUnion(other.writes)
        fixed.formUnion(other.fixed)
        constants.formUnion(other.constants)
        results.formUnion(other.results)
        lanes = lanes || other.lanes
        locals.merge(other.locals, uniquingKeysWith: max)
        surface = surface || other.surface
        textures.formUnion(other.textures)
        stores.formUnion(other.stores)
        samples = samples || other.samples
        texel = texel || other.texel
        position = position || other.position
        handed.merge(other.handed) { first, _ in first }
        taken.merge(other.taken) { first, _ in first }
        helpers.formUnion(other.helpers)
    }
}
