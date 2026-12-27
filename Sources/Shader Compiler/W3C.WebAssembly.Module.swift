internal import W3C_WebAssembly

extension W3C.WebAssembly.Module {
    func signature(at index: Int) -> W3C.WebAssembly.Signature? {
        guard index >= 0 else { return nil }
        return signature(of: Ordinal(UInt(index)))
    }

    func function(at index: Int) -> W3C.WebAssembly.Function? {
        let first = imported.count
        guard index >= first else { return nil }
        let place = index - first
        guard (0..<functions.count).contains(place) else { return nil }
        return functions[place]
    }
}
