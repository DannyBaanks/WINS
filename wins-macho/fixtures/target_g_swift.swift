class Box {
    var value: Int
    init(_ v: Int) { self.value = v }
    func doubled() -> Int { return value * 2 }
}

@_cdecl("main")
public func main_entry(argc: Int32, argv: UnsafePointer<UnsafePointer<CChar>?>?) -> Int32 {
    let b = Box(21)
    return Int32(b.doubled())
}
