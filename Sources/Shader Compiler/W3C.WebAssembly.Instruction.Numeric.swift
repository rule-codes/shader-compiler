internal import W3C_WebAssembly

extension W3C.WebAssembly.Instruction.Numeric {
    func offset(from first: Self) -> Int { Int(rawValue) - Int(first.rawValue) }
}
