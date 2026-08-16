// Keccak-256, in pure Swift.
//
// Why not use a library. The registry reads need exactly two hashes: the 4-byte
// selector of a Solidity signature, and keccak256(utf8(did)) for the indexed
// dynamic-string topic of `RootUpdated`. The reference app gets both from
// Trust Wallet Core's `Hash.keccak256`. Depending on WalletCore here would put
// a large C++ binary plus a matched dynamic SwiftProtobuf framework into the
// dependency graph of every host that embeds this SDK, and dyld has to resolve
// that framework at launch, so a bank embedding us for identity reads would
// inherit an embedding problem for a hash function.
//
// This is Keccak-256 as Ethereum uses it, which is NOT SHA3-256: the padding
// domain byte is 0x01, not SHA-3's 0x06. Getting that wrong produces a
// plausible-looking digest that matches nothing on chain, so the tests pin real
// on-chain values (selectors cross-checked against `cast sig`) rather than
// self-generated ones.

import Foundation

/// Keccak-256 (Ethereum's variant, `pad10*1` with the 0x01 domain byte).
enum Keccak256 {

    /// Digest of `input`: 32 bytes.
    static func hash(_ input: Data) -> Data {
        var state = [UInt64](repeating: 0, count: 25)
        let rate = 136 // 1600 - 2*256 bits, in bytes

        // Absorb full blocks.
        var offset = 0
        while input.count - offset >= rate {
            absorb(&state, input, offset: offset, count: rate)
            keccakF1600(&state)
            offset += rate
        }

        // Pad the tail: 0x01, zeros, and 0x80 in the last byte of the block.
        // When the remainder is rate-1 both land in the same byte, which is
        // why this is an OR and not two writes.
        var block = [UInt8](repeating: 0, count: rate)
        let remaining = input.count - offset
        if remaining > 0 {
            input.withUnsafeBytes { raw in
                let base = raw.bindMemory(to: UInt8.self).baseAddress!
                for i in 0..<remaining { block[i] = base[offset + i] }
            }
        }
        block[remaining] = 0x01
        block[rate - 1] |= 0x80
        absorb(&state, Data(block), offset: 0, count: rate)
        keccakF1600(&state)

        // Squeeze 32 bytes. The output is shorter than the rate, so one
        // permutation is enough and there is no squeeze loop.
        var out = Data(capacity: 32)
        for lane in 0..<4 {
            let value = state[lane]
            for byte in 0..<8 {
                out.append(UInt8(truncatingIfNeeded: value >> (8 * UInt64(byte))))
            }
        }
        return out
    }

    /// Digest of a UTF-8 string.
    static func hash(_ string: String) -> Data { hash(Data(string.utf8)) }

    // MARK: - internals

    /// XOR `count` bytes of `data` (from `offset`) into the state as
    /// little-endian lanes. Keccak lanes are little-endian regardless of host
    /// byte order, so this reads byte by byte rather than casting.
    private static func absorb(_ state: inout [UInt64], _ data: Data, offset: Int, count: Int) {
        data.withUnsafeBytes { raw in
            let base = raw.bindMemory(to: UInt8.self).baseAddress!
            for i in 0..<count {
                let lane = i / 8
                let shift = UInt64((i % 8) * 8)
                state[lane] ^= UInt64(base[offset + i]) << shift
            }
        }
    }

    private static let roundConstants: [UInt64] = [
        0x0000_0000_0000_0001, 0x0000_0000_0000_8082, 0x8000_0000_0000_808a,
        0x8000_0000_8000_8000, 0x0000_0000_0000_808b, 0x0000_0000_8000_0001,
        0x8000_0000_8000_8081, 0x8000_0000_0000_8009, 0x0000_0000_0000_008a,
        0x0000_0000_0000_0088, 0x0000_0000_8000_8009, 0x0000_0000_8000_000a,
        0x0000_0000_8000_808b, 0x8000_0000_0000_008b, 0x8000_0000_0000_8089,
        0x8000_0000_0000_8003, 0x8000_0000_0000_8002, 0x8000_0000_0000_0080,
        0x0000_0000_0000_800a, 0x8000_0000_8000_000a, 0x8000_0000_8000_8081,
        0x8000_0000_0000_8080, 0x0000_0000_8000_0001, 0x8000_0000_8000_8008,
    ]

    /// Rho rotation amounts, in the order the rho-pi lane walk visits them.
    private static let rotations: [UInt64] = [
        1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14,
        27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44,
    ]

    /// Pi lane permutation, same order as `rotations`.
    private static let piLanes: [Int] = [
        10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4,
        15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1,
    ]

    @inline(__always)
    private static func rotl(_ x: UInt64, _ n: UInt64) -> UInt64 {
        // n is always in 1...63 here, so the shifts cannot be undefined.
        (x << n) | (x >> (64 - n))
    }

    private static func keccakF1600(_ state: inout [UInt64]) {
        var lanes = [UInt64](repeating: 0, count: 5)

        for round in 0..<24 {
            // Theta
            for i in 0..<5 {
                lanes[i] = state[i] ^ state[i + 5] ^ state[i + 10] ^ state[i + 15] ^ state[i + 20]
            }
            for i in 0..<5 {
                let t = lanes[(i + 4) % 5] ^ rotl(lanes[(i + 1) % 5], 1)
                for j in stride(from: 0, to: 25, by: 5) { state[j + i] ^= t }
            }

            // Rho + Pi, as a single walk carrying one lane forward.
            var carried = state[1]
            for i in 0..<24 {
                let target = piLanes[i]
                let held = state[target]
                state[target] = rotl(carried, rotations[i])
                carried = held
            }

            // Chi
            for j in stride(from: 0, to: 25, by: 5) {
                for i in 0..<5 { lanes[i] = state[j + i] }
                for i in 0..<5 {
                    state[j + i] = lanes[i] ^ (~lanes[(i + 1) % 5] & lanes[(i + 2) % 5])
                }
            }

            // Iota
            state[0] ^= roundConstants[round]
        }
    }
}
