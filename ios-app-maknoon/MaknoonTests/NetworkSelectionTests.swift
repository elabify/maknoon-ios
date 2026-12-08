import XCTest
@testable import Maknoon

/// Locks which chain a credential is presented and verified on: the verifier's
/// `filter.networks` clause crossed with the credential's anchors, the chains
/// this build can read, and the holder's configured preference.
///
/// `kat` is the cross-platform contract: byte-identical to
/// elabify-core/test-vectors/network-selection.kat.json, which the TypeScript
/// suite reads directly and the Kotlin suite loads from its test resources.
/// Keep the three in sync; the point of the corpus is that they cannot
/// silently disagree about which ledger a credential gets checked on.
final class NetworkSelectionTests: XCTestCase {

    static let kat = #"""
{
  "$schema": "https://elabify.org/kat/v1.json",
  "function": "selectNetwork",
  "description": "Which chain a holder presents/verifies a credential on. Crosses the verifier's filter.networks clause with the credential's anchors, the chains this build can actually read, and the holder's configured preference. Shared contract for the TypeScript, Swift and Kotlin implementations. Reason codes are part of the contract: a holder must be able to say WHY no network worked, because 'verification failed' is not actionable and 'no constraint' must never be confused with 'nothing matched'.",
  "notes": [
    "An absent clause and a wildcard clause both mean 'no constraint'. They are distinct on the wire but identical in effect, and both must behave like every request written before the clause existed.",
    "An unknown clause mode fails CLOSED (selects nothing). A verifier that sends a mode we do not understand is stating a constraint we cannot honour, and guessing would present on a chain it may reject.",
    "Preference is honoured only when it survives every other filter. It is a tiebreak, never an override: a holder cannot force a chain the verifier refuses or the build cannot read.",
    "Ordering is the credential's own anchor order, so two platforms given identical input always pick the same chain."
  ],
  "vectors": [
    {
      "name": "no-constraint-prefers-holder-choice",
      "input": {
        "requested": null,
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:8453",
        "reason": "preferred"
      }
    },
    {
      "name": "wildcard-behaves-exactly-like-absent",
      "input": {
        "requested": {
          "mode": "wildcard"
        },
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:8453",
        "reason": "preferred"
      }
    },
    {
      "name": "verifier-allow-list-overrides-holder-preference",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:11155111"
          ]
        },
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:11155111",
        "reason": "requested"
      }
    },
    {
      "name": "no-preference-takes-first-anchor-order-within-the-allow-set",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:8453",
            "eip155:11155111"
          ]
        },
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "preferred": null
      },
      "expected": {
        "chain": "eip155:11155111",
        "reason": "requested"
      }
    },
    {
      "name": "preference-unreachable-falls-back-without-failing",
      "input": {
        "requested": null,
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:11155111",
        "reason": "only-option"
      }
    },
    {
      "name": "clause-excludes-every-anchor",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:1"
          ]
        },
        "anchors": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453",
          "eip155:1"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "none-requested-by-verifier"
      }
    },
    {
      "name": "permitted-but-this-build-cannot-read-it",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:1"
          ]
        },
        "anchors": [
          "eip155:1"
        ],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "none-reachable"
      }
    },
    {
      "name": "credential-has-no-anchors-at-all",
      "input": {
        "requested": null,
        "anchors": [],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "no-anchors"
      }
    },
    {
      "name": "unknown-mode-fails-closed",
      "input": {
        "requested": {
          "mode": "denylist",
          "list": [
            "eip155:1"
          ]
        },
        "anchors": [
          "eip155:11155111"
        ],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "unsupported-clause"
      }
    },
    {
      "name": "allow-with-missing-list-is-empty-not-wildcard",
      "input": {
        "requested": {
          "mode": "allow"
        },
        "anchors": [
          "eip155:11155111"
        ],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "none-requested-by-verifier"
      }
    },
    {
      "name": "allow-with-empty-list-is-empty-not-wildcard",
      "input": {
        "requested": {
          "mode": "allow",
          "list": []
        },
        "anchors": [
          "eip155:11155111"
        ],
        "reachable": [
          "eip155:11155111"
        ],
        "preferred": null
      },
      "expected": {
        "chain": null,
        "reason": "none-requested-by-verifier"
      }
    },
    {
      "name": "duplicate-anchors-do-not-change-the-pick",
      "input": {
        "requested": null,
        "anchors": [
          "eip155:11155111",
          "eip155:11155111",
          "eip155:8453"
        ],
        "reachable": [
          "eip155:11155111",
          "eip155:8453"
        ],
        "preferred": null
      },
      "expected": {
        "chain": "eip155:11155111",
        "reason": "only-option"
      }
    },
    {
      "name": "caip2-match-is-case-insensitive",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "EIP155:8453"
          ]
        },
        "anchors": [
          "eip155:8453"
        ],
        "reachable": [
          "eip155:8453"
        ],
        "preferred": null
      },
      "expected": {
        "chain": "eip155:8453",
        "reason": "requested"
      }
    },
    {
      "name": "preference-not-permitted-by-verifier-is-ignored-silently",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:11155111"
          ]
        },
        "anchors": [
          "eip155:8453",
          "eip155:11155111"
        ],
        "reachable": [
          "eip155:8453",
          "eip155:11155111"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:11155111",
        "reason": "requested"
      }
    },
    {
      "name": "single-permitted-reachable-anchor-equals-preference",
      "input": {
        "requested": {
          "mode": "allow",
          "list": [
            "eip155:8453"
          ]
        },
        "anchors": [
          "eip155:8453"
        ],
        "reachable": [
          "eip155:8453"
        ],
        "preferred": "eip155:8453"
      },
      "expected": {
        "chain": "eip155:8453",
        "reason": "preferred"
      }
    }
  ]
}
"""#

    private func clause(_ raw: [String: Any]?) -> VerifierFilterClause? {
        guard let raw else { return nil }
        return VerifierFilterClause(
            mode: raw["mode"] as! String,
            list: raw["list"] as? [String]
        )
    }

    func testSelectionKAT() throws {
        let doc = try JSONSerialization.jsonObject(with: Data(Self.kat.utf8)) as! [String: Any]
        let vectors = doc["vectors"] as! [[String: Any]]
        // Guard the corpus itself: a mis-embedded or emptied KAT would turn
        // every assertion below into zero assertions and still report a pass.
        XCTAssertGreaterThanOrEqual(vectors.count, 15, "KAT corpus looks truncated")

        for v in vectors {
            let name = v["name"] as! String
            let input = v["input"] as! [String: Any]
            let expected = v["expected"] as! [String: Any]

            let got = NetworkSelector.select(
                requested: clause(input["requested"] as? [String: Any]),
                anchors: input["anchors"] as! [String],
                reachable: input["reachable"] as! [String],
                preferred: input["preferred"] as? String
            )
            XCTAssertEqual(got.chain, expected["chain"] as? String, "chain mismatch: \(name)")
            XCTAssertEqual(
                got.reason.rawValue,
                expected["reason"] as! String,
                "reason mismatch: \(name)"
            )
        }
    }

    /// A null chain with no explanation is the failure the helper exists to
    /// prevent: the sheet would render an empty string and tell the holder
    /// nothing at all.
    func testEveryFailureReasonExplainsItself() {
        let failures: [(VerifierFilterClause?, [String], [String])] = [
            (nil, [], ["eip155:8453"]),
            (VerifierFilterClause(mode: "allow", list: ["eip155:1"]), ["eip155:8453"], ["eip155:8453"]),
            (VerifierFilterClause(mode: "allow", list: ["eip155:1"]), ["eip155:1"], ["eip155:8453"]),
            (VerifierFilterClause(mode: "nonsense", list: nil), ["eip155:8453"], ["eip155:8453"]),
        ]
        for (requested, anchors, reachable) in failures {
            let sel = NetworkSelector.select(
                requested: requested, anchors: anchors, reachable: reachable, preferred: nil
            )
            XCTAssertNil(sel.chain)
            let msg = NetworkSelector.explain(sel, label: { $0 }, requested: requested)
            XCTAssertNotNil(msg, "reason \(sel.reason.rawValue) has no explanation")
            XCTAssertFalse(msg?.isEmpty ?? true)
        }
    }

    func testSuccessExplainsNothing() {
        let sel = NetworkSelector.select(
            requested: nil, anchors: ["eip155:8453"], reachable: ["eip155:8453"], preferred: nil
        )
        XCTAssertEqual(sel.chain, "eip155:8453")
        XCTAssertNil(NetworkSelector.explain(sel, label: { $0 }, requested: nil))
    }

    /// The holder's preference is a tiebreak, never an override: it can never
    /// pull a chain past the verifier's clause or past what this build reads.
    func testPreferenceNeverOverridesTheVerifier() {
        let sel = NetworkSelector.select(
            requested: VerifierFilterClause(mode: "allow", list: ["eip155:11155111"]),
            anchors: ["eip155:8453", "eip155:11155111"],
            reachable: ["eip155:8453", "eip155:11155111"],
            preferred: "eip155:8453"
        )
        XCTAssertEqual(sel.chain, "eip155:11155111")
    }

    func testPreferenceNeverOverridesReachability() {
        let sel = NetworkSelector.select(
            requested: nil,
            anchors: ["eip155:8453", "eip155:11155111"],
            reachable: ["eip155:11155111"],
            preferred: "eip155:8453"
        )
        XCTAssertEqual(sel.chain, "eip155:11155111")
    }
}
