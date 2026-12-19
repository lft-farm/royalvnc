import Foundation
import XCTest

@testable import RoyalVNCKit

/// The ARD handshake exchanges and hashes every Diffie-Hellman value at the key length the server advertises.
final class ARDDiffieHellmanKeyAgreementTests: XCTestCase {
	private typealias Agreement = VNCProtocol.ARDAuthentication.DiffieHellmanKeyAgreement

	// Every value modulo 23 fits in one byte, so a key length of two always needs a leading zero.
	private let prime = 23
	private let generator = 5
	private let peerKey = 8

	func testValuesAreLeftPaddedToKeyLength() throws {
		for _ in 0..<50 {
			let agreement = try XCTUnwrap(Agreement(prime: Data([0, UInt8(prime)]),
													generator: Data([UInt8(generator)]),
													peerKey: Data([0, UInt8(peerKey)]),
													keyLength: 2))

			XCTAssertEqual(agreement.privateKey.count, 2)

			let exponent = Int(try XCTUnwrap(agreement.privateKey.last))

			XCTAssertEqual([UInt8](agreement.publicKey), [0, UInt8(power(generator, exponent))])
			XCTAssertEqual([UInt8](agreement.secretKey), [0, UInt8(power(peerKey, exponent))])
		}
	}

	func testValuesWiderThanKeyLengthAreRejected() {
		// Modulo 257, the public value is 256 (two bytes) whenever the private key is odd.
		let agreements = (0..<50).map { _ in
			Agreement(prime: Data([1, 1]),
					  generator: Data([1, 0]),
					  peerKey: Data([1, 0]),
					  keyLength: 1)
		}

		XCTAssertTrue(agreements.contains { $0 == nil })
		XCTAssertTrue(agreements.compactMap { $0 }.allSatisfy { $0.publicKey.count == 1 && $0.secretKey.count == 1 })
	}

	/// Plain repeated multiplication, independent of `BigNum`.
	private func power(_ base: Int, _ exponent: Int) -> Int {
		(0..<exponent).reduce(1) { result, _ in result * base % prime }
	}
}
