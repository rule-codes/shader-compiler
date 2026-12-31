#if Package
    import Byte
    import Either
    public import File_System
    import Git
    import Git_Client
    internal import Package
    import Process
    public import Shader_Compiler

    extension Shader.Compiler {
        public struct Package {
            public var root: File_System::File.Path
            public var toolchain: File_System::File.Path
            public var sdk: Swift.String

            public init(root: File_System::File.Path, toolchain: File_System::File.Path, sdk: Swift.String) {
                self.root = root
                self.toolchain = toolchain
                self.sdk = sdk
            }
        }
    }

    extension Shader.Compiler.Package {
        public func sources() throws(Error) -> [Source] {
            let paths: [Swift.String]
            do throws(Git.Client.Error) {
                paths = try Git.Client().paths(at: root)
            } catch {
                throw .files(root, error)
            }
            var sources: [Source] = []
            for tracked in paths.sorted().compactMap(Git.Path.init(rawValue:)) {
                let path = tracked.description
                guard path.hasPrefix("Sources/"), path.hasSuffix(".swift") else { continue }
                guard File_System::File(try self.path(path)).stat.isFile else { continue }
                let contents = Swift.String(decoding: try bytes(at: path), as: Swift.UTF8.self)
                guard let file = Shader.Compiler.File(reading: contents) else { continue }
                sources.append(.init(path: tracked, contents: contents, file: file))
            }
            return sources
        }

        public func generated(_ sources: [Source]) throws(Error) -> [Generated] {
            var modules: [Swift.String: W3C.WebAssembly.Module] = [:]
            var generated: [Generated] = []
            for source in sources {
                let module: W3C.WebAssembly.Module
                if let known = modules[source.file.target] {
                    module = known
                } else {
                    module = try self.module(of: source.file.target)
                    modules[source.file.target] = module
                }
                generated.append(.init(path: source.path, current: source.contents, wanted: try contents(of: source.file, from: module)))
            }
            return generated
        }

        public func write(_ generated: Generated) throws(Error) {
            let path = try path(generated.path.description)
            let bytes = generated.wanted.utf8.map(Byte.init(bitPattern:))
            do throws(File_System::File.System.Write.Atomic.Error) {
                try File_System::File(path).write.atomic(contentsOf: bytes)
            } catch {
                throw .write(generated.path, error)
            }
        }

        private func contents(of file: Shader.Compiler.File, from module: W3C.WebAssembly.Module) throws(Error) -> Swift.String {
            do throws(Shader.Compiler.Error) {
                switch file.language {
                case .metal: return file.contents(try Shader.Compiler.metal(module).text)
                case .wgsl: return file.contents(try Shader.Compiler.wgsl(module).mapValues(\.text))
                }
            } catch {
                throw .text(file, error)
            }
        }

        private func module(of target: Swift.String) throws(Error) -> W3C.WebAssembly.Module {
            let build = "\(root)/.build/wasm32-unknown-wasip1/release"
            try run(
                "\(toolchain)/swift",
                [
                    "build", "--swift-sdk", sdk, "--build-system", "native",
                    "-c", "release", "--target", target, "-Xswiftc", "-Ounchecked", "-Xswiftc", "-DSHADER",
                    "-Xswiftc", "-Wwarning", "-Xswiftc", "StrictMemorySafety",
                    "-Xswiftc", "-Xfrontend", "-Xswiftc", "-disable-stack-protector",
                    "-Xswiftc", "-Xllvm", "-Xswiftc", "-sink-common-insts=false", "-Xswiftc", "-Xllvm", "-Xswiftc", "-hoist-common-insts=false",
                    "-Xswiftc", "-Xllvm", "-Xswiftc", "-enable-tail-merge=false",
                ],
                as: .compile(target: target)
            )
            let own = "\(build)/\(Package::Package.Module(of: target).name).build/"
            let found = try run("/usr/bin/find", [build, "-name", "*.o", "-type", "f"], as: .list(folder: build))
            let objects = found.split(separator: "\n").map(Swift.String.init).sorted()
            let linked = "\(build)/shader.wasm"
            try run(
                "\(toolchain)/wasm-ld",
                ["--no-entry", "--gc-sections", "--allow-undefined", "--strip-debug"] + objects.filter { $0.hasPrefix(own) }
                    + ["--start-lib"] + objects.filter { !$0.hasPrefix(own) } + ["--end-lib", "-o", linked],
                as: .link(target: target)
            )
            let binary = try bytes(at: ".build/wasm32-unknown-wasip1/release/shader.wasm")
            do throws(W3C.WebAssembly.Error) {
                return try .parse(binary)
            } catch {
                throw .module(target: target, error)
            }
        }

        private func path(_ relative: Swift.String) throws(Error) -> File_System::File.Path {
            let whole: Swift.String = "\(root)/" + relative
            do throws(File_System::File.Path.Error) {
                return try File_System::File.Path(whole)
            } catch {
                throw .path(relative, error)
            }
        }

        private func bytes(at relative: Swift.String) throws(Error) -> [Byte] {
            let path = try path(relative)
            do throws(Either<File_System::File.System.Read.Full.Error, Never>) {
                return try File_System::File(path).read.full { view in
                    var storage: [Byte] = []
                    storage.reserveCapacity(view.count)
                    for index in view.indices { storage.append(view[index]) }
                    return storage
                }
            } catch {
                switch error {
                case .left(let error): throw .read(relative, error)
                }
            }
        }

        @discardableResult
        private func run(_ program: Swift.String, _ arguments: [Swift.String], as step: Step) throws(Error) -> Swift.String {
            let output: Process.Output
            do throws(Process.Error) {
                output = try Process.Spawn.run(
                    .init(executable: program, arguments: arguments, stdout: .pipe, stderr: .pipe, directory: root)
                )
            } catch {
                throw .start(step, program: program, error)
            }
            let printed = Self.text(output.stdout)
            guard output.status == .exited(code: 0) else {
                throw .step(step, output: "\(printed)\(Self.text(output.stderr))")
            }
            return printed
        }

        private static func text(_ bytes: [Swift.UInt8]?) -> Swift.String {
            Swift.String(decoding: [bytes].compactMap { $0 }.joined(), as: Swift.UTF8.self)
        }
    }
#endif
