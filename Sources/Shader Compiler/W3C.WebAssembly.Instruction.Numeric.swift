internal import W3C_WebAssembly

extension W3C.WebAssembly.Instruction.Numeric {
    /// How many operations after `first` this one comes, in the order of their codes: the place of an operation in
    /// a group of operations of one kind.
    func offset(from first: Self) -> Int { Int(rawValue) - Int(first.rawValue) }
}
