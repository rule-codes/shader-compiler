#if Package && (os(macOS) || os(Linux))
    import File_System
    import Git
    import Shader_Compiler
    import Shader_Compiler_Package
    import Testing

    @Suite struct `Shader.Compiler.Package Tests` {
        static let linker =
            "for last; do :; done; printf '\\000asm\\001\\000\\000\\000\\001\\006\\001\\140\\002\\177\\177\\000\\003\\002\\001\\000\\007\\017\\001\\013kernel_fill\\000\\000\\012\\004\\001\\002\\000\\013' > \"$last\""

        static let build = ".build/wasm32-unknown-wasip1/release"

        static let builder = "mkdir -p \(build)/Kit.build"

        static let wgsl = "// rule shader (WGSL): Kit, Kit.kernels\n"

        static func stage(_ files: [Swift.String: Swift.String], swift: Swift.String = builder, linker: Swift.String = linker) throws -> Folder {
            let folder = try Folder([:])
            try folder.write("let package = 1\n", to: "kit/Package.swift")
            try folder.write(".build\n", to: "kit/.gitignore")
            for (name, text) in files { try folder.write(text, to: "kit/\(name)") }
            try folder.tool("swift", swift)
            try folder.tool("wasm-ld", linker)
            try folder.commit("kit")
            return folder
        }

        static func package(_ folder: Folder) -> Shader.Compiler.Package {
            .init(root: File.Path("\(folder.path)/kit"), toolchain: File.Path("\(folder.path)/bin"), sdk: "given-sdk")
        }

        static func refusal(_ folder: Folder) throws -> Swift.String {
            let package = package(folder)
            do throws(Shader.Compiler.Package.Error) {
                _ = try package.generated(try package.sources())
                return "none"
            } catch {
                return "\(error)"
            }
        }

        @Test func `each file of a target gets its text from one build, and what is no shader source is passed over`() throws {
            let folder = try Self.stage([
                "Sources/Kit/B.swift": "// rule shader: Kit, Kit.metal\n",
                "Sources/Kit/A.swift": Self.wgsl,
                "Sources/Kit/Kit.swift": "public enum Kit {}\n",
                "Sources/Kit/Gone.swift": Self.wgsl,
                "Sources/Kit/Kit.txt": Self.wgsl,
                "Other/Kit.swift": Self.wgsl,
            ])
            try folder.remove("kit/Sources/Kit/Gone.swift")
            let package = Self.package(folder)
            let sources = try package.sources()
            #expect(sources.map(\.path.description) == ["Sources/Kit/A.swift", "Sources/Kit/B.swift"])
            #expect(sources.map(\.file.language) == [.wgsl, .metal])
            let stale = try package.generated(sources)
            #expect(stale.map(\.path.description) == ["Sources/Kit/A.swift", "Sources/Kit/B.swift"])
            #expect(stale.map(\.current) == [Self.wgsl, "// rule shader: Kit, Kit.metal\n"])
            #expect(stale.map(\.fresh) == [false, false])
            #expect(stale.first?.wanted.contains("static let kernels: [Swift.String: Swift.String] = [") == true)
            #expect(stale.last?.wanted.contains("static let metal = #\"\"\"") == true)
            for file in stale { try package.write(file) }
            #expect(try folder.read("kit/Sources/Kit/A.swift") == stale.first?.wanted)
            #expect(try package.generated(try package.sources()).map(\.fresh) == [true, true])
            #expect(
                try folder.read("calls").split(separator: "\n").map { $0.split(separator: " ").prefix(2).joined(separator: " ") } == [
                    "swift build", "wasm-ld --no-entry",
                    "swift build", "wasm-ld --no-entry",
                ]
            )
        }

        @Test func `a target is built with the SDK the caller gives, and nothing runs before there is a source`() throws {
            let folder = try Self.stage(["Sources/Kit/A.swift": Self.wgsl])
            let package = Self.package(folder)
            #expect(try package.generated([]).isEmpty)
            let sources = try package.sources()
            #expect(throws: (any Swift.Error).self) { try folder.read("calls") }
            _ = try package.generated(sources)
            #expect(try folder.read("calls").hasPrefix("swift build --swift-sdk given-sdk --build-system native -c release --target Kit "))
        }

        @Test func `the objects of the target are linked, and the others only where they are asked for`() throws {
            let folder = try Self.stage(
                ["Sources/Kit/A.swift": Self.wgsl],
                swift: "\(Self.builder) \(Self.build)/Other.build\ntouch \(Self.build)/Kit.build/b.o \(Self.build)/Kit.build/a.o \(Self.build)/Other.build/c.o"
            )
            let package = Self.package(folder)
            _ = try package.generated(try package.sources())
            let whole = "\(folder.path)/kit/\(Self.build)"
            #expect(
                try folder.read("calls").split(separator: "\n").last
                    == "wasm-ld --no-entry --gc-sections --allow-undefined --strip-debug \(whole)/Kit.build/a.o \(whole)/Kit.build/b.o --start-lib \(whole)/Other.build/c.o --end-lib -o \(whole)/shader.wasm"
            )
        }

        @Test func `what stops a shader from being made is named with its step`() throws {
            let source = ["Sources/Kit/A.swift": Self.wgsl]
            let bare = try Folder(["kit/Package.swift": ""])
            #expect(try Self.refusal(bare).hasPrefix("cannot list the files of \(bare.path)/kit: "))
            #expect(try Self.refusal(Self.stage(source, swift: "echo out; echo told >&2; exit 3")) == "cannot compile Kit:\nout\ntold\n")
            #expect(try Self.refusal(Self.stage(source, swift: "exit 0")).hasPrefix("cannot list "))
            #expect(try Self.refusal(Self.stage(source, linker: "exit 1")) == "cannot link Kit:\n")
            #expect(try Self.refusal(Self.stage(source, linker: "exit 0")).hasPrefix("cannot read \(Self.build)/shader.wasm: "))
            #expect(try Self.refusal(Self.stage(source, linker: "for last; do :; done; echo text > \"$last\"")).hasPrefix("Kit did not link to a module: "))
            #expect(try Self.refusal(Self.stage(source, linker: "for last; do :; done; printf '\\000asm\\001\\000\\000\\000' > \"$last\"")).hasPrefix("Kit has no text in "))
            let absent = try Self.stage(source)
            try absent.remove("bin/swift")
            #expect(try Self.refusal(absent).hasPrefix("cannot compile Kit: \(absent.path)/bin/swift did not start: "))
            #expect(try Self.refusal(Self.stage(["Sources/Kit/A\u{1}.swift": Self.wgsl])).hasPrefix("Sources/Kit/A\u{1}.swift is not a path: "))
        }

        @Test func `a file whose folder is gone is not written`() throws {
            let folder = try Self.stage(["Sources/Kit/A.swift": Self.wgsl])
            let package = Self.package(folder)
            let generated = try #require(try package.generated(try package.sources()).first)
            try folder.remove("kit/Sources/Kit")
            var refused = ""
            do throws(Shader.Compiler.Package.Error) {
                try package.write(generated)
            } catch {
                refused = "\(error)"
            }
            #expect(refused.hasPrefix("cannot write Sources/Kit/A.swift: "))
        }
    }
#endif
