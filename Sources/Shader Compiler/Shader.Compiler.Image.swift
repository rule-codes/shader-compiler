internal import Apple_Metal_Shading_Language
internal import Binary
internal import Byte
internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler {
    struct Image {
        var start: Int32 = 0
        var words: [UInt32] = []

        init(_ module: W3C.WebAssembly.Module) {
            var pieces: [(start: Int32, bytes: [Byte])] = []
            pieces.reserveCapacity(module.data.count)
            let hashes = Self.segments(named: Self.hash, in: module)
            for (index, data) in module.data.enumerated() where data.memory == 0 && !hashes.contains(index) {
                guard case .i32(let start)? = data.offset?.first else { continue }
                pieces.append((start, data.bytes))
            }
            guard let low = pieces.lazy.map(\.start).min(), let high = pieces.lazy.map({ Int($0.start) &+ $0.bytes.count }).max() else { return }
            let base = low & ~3
            var words = [UInt32](repeating: 0, count: max(0, (high &- Int(base) &+ 3) / 4))
            for piece in pieces {
                for (place, byte) in piece.bytes.enumerated() {
                    let at = Int(piece.start) &- Int(base) &+ place
                    let word = at / 4
                    if (0..<words.count).contains(word) { words[word] |= UInt32(byte.bitPattern) << (8 * (at % 4)) }
                }
            }
            start = base
            self.words = words
        }
    }
}

extension Shader.Compiler.Image {
    static let name = "shader_image"

    var item: Apple.MetalShadingLanguage.Source.Item { .constants(.uint, Self.name, words.map { .uint($0) }) }
}

extension Shader.Compiler.Image {
    static let hash = ".swift_modhash"

    static func segments(named name: String, in module: W3C.WebAssembly.Module) -> Set<Int> {
        var found: Set<Int> = []
        for section in module.custom where section.name == "name" {
            var rest = ArraySlice(section.bytes)
            while let id = rest.popFirst() {
                guard let size = number(&rest), rest.count >= size else { break }
                var names = rest.prefix(size)
                rest = rest.dropFirst(size)
                guard id.bitPattern == 9, let count = number(&names) else { continue }
                for _ in 0..<count {
                    guard let index = number(&names), let length = number(&names), names.count >= length else { break }
                    if String(decoding: names.prefix(length).map(\.bitPattern), as: UTF8.self) == name { found.insert(index) }
                    names = names.dropFirst(length)
                }
            }
        }
        return found
    }

    private static func number(_ bytes: inout ArraySlice<Byte>) -> Int? {
        do throws(Binary.LEB128.Error) {
            return Int(try Binary.LEB128.Unsigned<UInt32>().parse(&bytes))
        } catch {
            return nil
        }
    }
}
