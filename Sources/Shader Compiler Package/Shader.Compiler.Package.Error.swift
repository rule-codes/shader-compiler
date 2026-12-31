#if Package
    public import File_System
    public import Git
    public import Git_Client
    public import Process
    public import Shader_Compiler

    extension Shader.Compiler.Package {
        public enum Error: Swift.Error {
            case files(File_System::File.Path, Git.Client.Error)
            case path(Swift.String, File_System::File.Path.Error)
            case read(Swift.String, File_System::File.System.Read.Full.Error)
            case write(Git.Path, File_System::File.System.Write.Atomic.Error)
            case start(Step, program: Swift.String, Process.Error)
            case step(Step, output: Swift.String)
            case module(target: Swift.String, W3C.WebAssembly.Error)
            case text(Shader.Compiler.File, Shader.Compiler.Error)
        }
    }

    extension Shader.Compiler.Package.Error: CustomStringConvertible {
        public var description: Swift.String {
            switch self {
            case .files(let root, let error): "cannot list the files of \(root): \(error)"
            case .path(let path, let error): "\(path) is not a path: \(error)"
            case .read(let path, let error): "cannot read \(path): \(error)"
            case .write(let path, let error): "cannot write \(path): \(error)"
            case .start(let step, let program, let error): "cannot \(step): \(program) did not start: \(error)"
            case .step(let step, let output): "cannot \(step):\n\(output)"
            case .module(let target, let error): "\(target) did not link to a module: \(error)"
            case .text(let file, let error): "\(file.target) has no text in \(file.language): \(error)"
            }
        }
    }
#endif
