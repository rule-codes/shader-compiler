internal import Apple_Metal_Shading_Language
internal import Binary
internal import Byte
internal import Shader
internal import W3C_WebAssembly

extension Shader.Compiler {
    /// The data a module starts with, as words from the first address any lies at, but for Swift's module hashes.
    struct Image {
        var start: Int32 = 0
        var words: [UInt32] = []

        init(_ module: W3C.WebAssembly.Module) {
            var pieces: [(start: Int, bytes: [Byte])] = []
            pieces.reserveCapacity(module.data.count)
            let hashes = Self.segments(named: Self.hash, in: module)
            for (index, data) in module.data.enumerated() where !hashes.contains(index) {
                guard case .i32(let start)? = data.offset?.first else { continue }
                pieces.append((Int(start), data.bytes))
            }
            guard let low = pieces.lazy.map(\.start).min(), let high = pieces.lazy.map({ $0.start + $0.bytes.count }).max() else { return }
            let base = low & ~3
            var words = [UInt32](repeating: 0, count: (high - base + 3) / 4)
            for piece in pieces {
                for (place, byte) in piece.bytes.enumerated() {
                    let at = piece.start + place - base
                    words[at / 4] |= UInt32(byte.bitPattern) << (8 * (at % 4))
                }
            }
            start = Int32(base)
            self.words = words
        }
    }
}

extension Shader.Compiler.Image {
    static let name = "shader_image"

    var item: Apple.MSL.Source.Item { .constants(.uint, Self.name, words.map { .uint($0) }) }
}

extension Shader.Compiler.Image {
    /// The name of the data Swift writes into every object it compiles: a hash of the object's LLVM module, taken over
    /// the paths of its build. No kernel reads it, and in the image it would make the kernels differ from one checkout
    /// of the same source to another.
    static let hash = ".swift_modhash"

    /// The indices of the module's data segments named `name`, from the data segment names of its name section
    /// (subsection 9 of WebAssembly's extended name section); none when the module keeps no names.
    static func segments(named name: String, in module: W3C.WebAssembly.Module) -> Set<Int> {
        var found: Set<Int> = []
        for section in module.custom where section.name == "name" {
            var rest = section.bytes[...]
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

    /// An unsigned number of WebAssembly's encoding, or nil where the bytes hold none.
    private static func number(_ bytes: inout ArraySlice<Byte>) -> Int? {
        do throws(Binary.LEB128.Error) {
            return Int(try Binary.LEB128.Unsigned<UInt32>().parse(&bytes))
        } catch {
            return nil
        }
    }
}
