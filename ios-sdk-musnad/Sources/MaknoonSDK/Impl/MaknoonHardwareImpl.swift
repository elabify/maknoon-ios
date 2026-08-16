import Foundation

/// ``MaknoonHardware``, deferred pending the native core distribution.
///
/// This is the one surface whose deferral is NOT about the reference app. Ledger
/// and Trezor support are five Rust cores compiled to XCFrameworks with UniFFI
/// Swift glue, built out of sibling workspaces and referenced by relative path.
/// A distributable Swift Package cannot reference a path outside itself, so they
/// have to arrive as versioned, checksummed binary targets first. That is
/// `scripts/package-ios-core-xcframeworks.sh`, and it needs a published release
/// to resolve from, which is a deliberate step and not something to slip into a
/// package manifest: a `binaryTarget` pointing at a URL that does not exist yet
/// makes the whole package unresolvable from a clean checkout.
struct MaknoonHardwareImpl: MaknoonHardware {

    let config: MaknoonConfig

    private static let deferral =
        "MaknoonHardware is wired when the Ledger and Trezor cores ship as checksummed "
        + "XCFramework binary targets; see scripts/package-ios-core-xcframeworks.sh"

    /// Empty rather than a throw.
    ///
    /// A host asks this to decide whether to show a device list, and no enrolled
    /// devices is the truthful answer for an SDK that cannot enrol one. Nothing
    /// is claimed by it: the answer would be the same on a fresh install.
    func enrolledDevices() async throws -> [DeviceRef] { [] }

    /// A stream that finishes immediately.
    ///
    /// Non-throwing by contract, so it cannot report the deferral, and a stream
    /// that never finishes would hang a host's discovery sheet forever with a
    /// spinner. Finishing empty surfaces as "no devices found", which a host
    /// already has to handle.
    func discover(kind: DeviceKind, transport: Transport) -> AsyncStream<DiscoveredDevice> {
        AsyncStream { continuation in
            config.logSink.log(
                MaknoonLogEvent(
                    level: .warn,
                    category: .hardware,
                    message: "Hardware discovery is not wired in this build"
                )
            )
            continuation.finish()
        }
    }

    func enroll(_ device: DiscoveredDevice, options: EnrollOptions) async throws -> DeviceRef {
        throw MaknoonError.configuration(Self.deferral)
    }

    func sign(_ tx: UnsignedTx, with device: DeviceRef) async throws -> SignedTx {
        throw MaknoonError.configuration(Self.deferral)
    }
}
