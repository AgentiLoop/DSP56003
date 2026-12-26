/// Public DSP56003 register-file storage.
public struct RegisterBank: Equatable, Sendable, RandomAccessCollection {
    private var words = [UInt32](repeating: 0, count: 64)
    public init() {}
    public var startIndex: Int { 0 }
    public var endIndex: Int { 64 }
    public subscript(index: Int) -> UInt32 {
        get { words[index & 63] }
        set { words[index & 63] = newValue }
    }
    public static func == (left: RegisterBank, right: RegisterBank) -> Bool {
        left.words.elementsEqual(right.words)
    }
}
