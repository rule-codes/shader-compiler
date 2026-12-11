public import Shader
public import W3C_WebAssembly

extension Shader.Compiler {
    @frozen public enum Error: Swift.Error, Sendable, Hashable {
        case entries
        case signature(entry: String)
        case recursion(function: Int)
        case value(W3C.WebAssembly.Value, function: Int)
        case instruction(String, function: Int)
        case block(function: Int)
        case imported(module: String, name: String)
        case constant(function: Int)
        case stage(entry: String)
        case malformed(function: Int)
    }
}
