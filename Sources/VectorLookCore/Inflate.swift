import Foundation

/// Minimal raw DEFLATE (RFC 1951) decoder, so the ZIP reader has no
/// platform dependencies and can be unit-tested anywhere.
public enum Inflate {
    public enum Failure: Error { case truncated, badBlockType, badStoredLength, badCode, badDistance, tooLarge }

    public static func decompress(_ input: [UInt8], expectedSize: Int? = nil, limit: Int = 256 << 20) throws -> [UInt8] {
        var s = State(input: input)
        var out: [UInt8] = []
        if let e = expectedSize, e > 0, e <= limit { out.reserveCapacity(e) }
        var final = false
        while !final {
            final = try s.bits(1) == 1
            switch try s.bits(2) {
            case 0:
                s.alignToByte()
                let len = try s.bits(16), nlen = try s.bits(16)
                guard len == (~nlen & 0xFFFF) else { throw Failure.badStoredLength }
                guard s.pos + len <= input.count else { throw Failure.truncated }
                out.append(contentsOf: input[s.pos..<(s.pos + len)])
                s.pos += len
            case 1:
                try inflateBlock(&s, &out, lit: fixedLit, dist: fixedDist, limit: limit)
            case 2:
                let (lit, dist) = try readDynamicTables(&s)
                try inflateBlock(&s, &out, lit: lit, dist: dist, limit: limit)
            default:
                throw Failure.badBlockType
            }
        }
        return out
    }

    // MARK: Bit reader

    struct State {
        let input: [UInt8]
        var pos = 0
        var bitBuf: UInt32 = 0
        var bitCnt = 0

        init(input: [UInt8]) { self.input = input }

        mutating func bits(_ n: Int) throws -> Int {
            while bitCnt < n {
                guard pos < input.count else { throw Failure.truncated }
                bitBuf |= UInt32(input[pos]) << UInt32(bitCnt)
                pos += 1
                bitCnt += 8
            }
            let v = Int(bitBuf & ((1 << UInt32(n)) - 1))
            bitBuf >>= UInt32(n)
            bitCnt -= n
            return v
        }

        mutating func alignToByte() { bitBuf = 0; bitCnt = 0 }
    }

    // MARK: Huffman

    struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offs = [Int](repeating: 0, count: 16)
            for i in 1..<16 { offs[i] = offs[i - 1] + counts[i - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (sym, l) in lengths.enumerated() where l != 0 {
                symbols[offs[l]] = sym
                offs[l] += 1
            }
        }

        func decode(_ s: inout State) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1..<16 {
                code |= try s.bits(1)
                let count = counts[len]
                if code - count < first { return symbols[index + (code - first)] }
                index += count
                first += count
                first <<= 1
                code <<= 1
            }
            throw Failure.badCode
        }
    }

    static let fixedLit: Huffman = {
        var l = [Int](repeating: 8, count: 288)
        for i in 144..<256 { l[i] = 9 }
        for i in 256..<280 { l[i] = 7 }
        return Huffman(lengths: l)
    }()
    static let fixedDist = Huffman(lengths: [Int](repeating: 5, count: 30))

    static let lenBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lenExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]

    static func readDynamicTables(_ s: inout State) throws -> (Huffman, Huffman) {
        let hlit = try s.bits(5) + 257
        let hdist = try s.bits(5) + 1
        let hclen = try s.bits(4) + 4
        let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
        var cl = [Int](repeating: 0, count: 19)
        for i in 0..<hclen { cl[order[i]] = try s.bits(3) }
        let clh = Huffman(lengths: cl)
        var lengths: [Int] = []
        while lengths.count < hlit + hdist {
            let sym = try clh.decode(&s)
            switch sym {
            case 0..<16: lengths.append(sym)
            case 16:
                guard let prev = lengths.last else { throw Failure.badCode }
                lengths.append(contentsOf: repeatElement(prev, count: 3 + (try s.bits(2))))
            case 17: lengths.append(contentsOf: repeatElement(0, count: 3 + (try s.bits(3))))
            default: lengths.append(contentsOf: repeatElement(0, count: 11 + (try s.bits(7))))
            }
        }
        guard lengths.count == hlit + hdist else { throw Failure.badCode }
        return (Huffman(lengths: Array(lengths[0..<hlit])), Huffman(lengths: Array(lengths[hlit...])))
    }

    static func inflateBlock(_ s: inout State, _ out: inout [UInt8], lit: Huffman, dist: Huffman, limit: Int) throws {
        while true {
            let sym = try lit.decode(&s)
            if sym < 256 {
                out.append(UInt8(sym))
            } else if sym == 256 {
                return
            } else {
                let li = sym - 257
                guard li < lenBase.count else { throw Failure.badCode }
                let len = lenBase[li] + (try s.bits(lenExtra[li]))
                let di = try dist.decode(&s)
                guard di < distBase.count else { throw Failure.badDistance }
                let d = distBase[di] + (try s.bits(distExtra[di]))
                guard d <= out.count else { throw Failure.badDistance }
                let start = out.count - d
                for k in 0..<len { out.append(out[start + k]) }
            }
            if out.count > limit { throw Failure.tooLarge }
        }
    }
}
