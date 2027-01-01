import Byte
import Testing

@testable import Shader_Compiler

extension `Shader.Compiler Tests` {
    @Suite
    struct Image {
        static func module(named: Bool) -> W3C.WebAssembly.Module {
            var module = W3C.WebAssembly.Module()
            module.data = [
                .init(memory: Ordinal(UInt(0)), offset: [.i32(1024)], bytes: (0..<16).map { Byte(bitPattern: UInt8($0) &* 37) }),
                .init(memory: Ordinal(UInt(0)), offset: [.i32(2048)], bytes: [1, 2, 3, 4].map { Byte(bitPattern: $0) }),
            ]
            guard named else { return module }
            let names: [UInt8] = [2, 0, 14] + Array(".swift_modhash".utf8) + [1, 7] + Array(".rodata".utf8)
            let section: [UInt8] = [9, UInt8(names.count)] + names
            module.custom = [.init(name: "name", bytes: section.map { Byte(bitPattern: $0) })]
            return module
        }

        @Test
        func `Swift's module hashes are left out of the image, so it does not change with the paths of a build`() {
            let image = Shader.Compiler.Image(Self.module(named: true))
            #expect(image.start == 2048)
            #expect(image.words == [0x0403_0201])
        }

        @Test
        func `Without names every data segment is in the image`() {
            let image = Shader.Compiler.Image(Self.module(named: false))
            #expect(image.start == 1024)
            #expect(image.words.count == (2048 + 4 - 1024) / 4)
        }

        static func image(_ pieces: [(start: Int32, bytes: [UInt8])]) -> Shader.Compiler.Image {
            var module = W3C.WebAssembly.Module()
            module.data = pieces.map { piece in
                .init(memory: Ordinal(UInt(0)), offset: [.i32(piece.start)], bytes: piece.bytes.map { Byte(bitPattern: $0) })
            }
            return Shader.Compiler.Image(module)
        }

        @Test
        func `Each byte stands at its own place in its word, from the word that holds the lowest`() {
            let image = Self.image([(start: 9, bytes: [1, 2, 3, 4]), (start: 6, bytes: [5, 6])])
            #expect(image.start == 4)
            #expect(image.words == [0x0605_0000, 0x0302_0100, 0x0000_0004])
        }

        @Test
        func `An image may stand at the lowest or the highest number an address has`() {
            let lowest = Self.image([(start: .min, bytes: [1])])
            #expect(lowest.start == .min)
            #expect(lowest.words == [1])
            let highest = Self.image([(start: .max, bytes: [1, 2])])
            #expect(highest.start == Int32.max - 3)
            #expect(highest.words == [0x0100_0000, 2])
        }

        @Test
        func `Data of another memory, or without a known place in memory, is not in the image`() {
            var module = Self.module(named: false)
            module.data[0].offset = nil
            #expect(Shader.Compiler.Image(module).words == [0x0403_0201])
            module.data[0].offset = [.globalGet(0)]
            #expect(Shader.Compiler.Image(module).words == [0x0403_0201])
            module.data[0].offset = [.i32(1024)]
            module.data[0].memory = 1
            #expect(Shader.Compiler.Image(module).words == [0x0403_0201])
            module.data = []
            #expect(Shader.Compiler.Image(module).words.isEmpty)
        }

        @Test
        func `The names of data are found past other names, and a section that ends too soon gives those it holds`() {
            let hash: [UInt8] = [0, 14] + Array(".swift_modhash".utf8)
            let rows: [(section: String, bytes: [UInt8], found: Set<Int>)] = [
                ("name", [1, 2, 0, 0, 9, 17, 1] + hash, [0]), ("name", [9, 21, 2] + hash + [1, 2, 65, 66], [0]), ("name", [9, 18, 2] + hash + [1], [0]),
                ("name", [9, 19, 2] + hash + [1, 14], [0]), ("name", [9, 18, 1] + hash, []), ("name", [9], []), ("name", [9, 0], []), ("name", [], []), ("producers", [9, 17, 1] + hash, []),
            ]
            for row in rows {
                var module = W3C.WebAssembly.Module()
                module.custom = [.init(name: row.section, bytes: row.bytes.map { Byte(bitPattern: $0) })]
                #expect(Shader.Compiler.Image.segments(named: ".swift_modhash", in: module) == row.found, "\(row.bytes)")
            }
        }
    }
}
