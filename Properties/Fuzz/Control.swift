import Darwin

@_cdecl("LLVMFuzzerTestOneInput")
public func control(_ bytes: UnsafePointer<UInt8>, _ count: Int) -> Int32 {
    guard count > 0 else { return 0 }
    guard count >= 2 else { return 0 }
    guard count >= 3 else { return 0 }
    if count >= 4 {
        print("planted four-byte crash")
        fflush(nil)
        abort()
    }
    return 0
}
