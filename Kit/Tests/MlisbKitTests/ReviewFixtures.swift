import Foundation
@testable import MlisbKit

/// A plan an agent rewrote: a short section grows several times over, keeping a few reworded lines.
enum PlanFixture {
    static let intro = """
    # Migration plan

    This document describes how the billing service moves to the new cluster.

    ## Goals

    - No customer-visible downtime.
    - Every step can be rolled back within ten minutes.


    """

    static let outro = """

    ## Appendix

    Dashboards and runbooks are linked from the team wiki.

    """

    static let oldSection = """
    ## Rollout

    The rollout happens in two phases, starting with the staging cluster.

    - Enable the flag for internal users.
    - Watch the error rate for a day.
    - Roll out to everyone if nothing breaks.

    Open questions are tracked in the team channel.

    """

    static let newSection = """
    ## Rollout

    The rollout happens in three phases, starting with the staging cluster and one canary region.

    ### Phase 1: internal

    Internal accounts go first. The on-call engineer owns the switch and announces it beforehand.

    | Step | Owner | Exit criterion |
    | --- | --- | --- |
    | Turn the flag on | on-call | visible in the admin panel |
    | Smoke test | QA | all checks green |
    | Sign-off | product | written approval |

    ### Phase 2: canary

    One region takes real traffic for two days.

    | Metric | Threshold | Action when crossed |
    | --- | --- | --- |
    | 5xx ratio | 0.5 % | pause and page |
    | p99 latency | 800 ms | pause |
    | Invoice mismatches | 1 | roll back |

    - Watch the error rate for two days before each step.

    ### Phase 3: everyone

    | Day | Share of traffic |
    | --- | --- |
    | Monday | 10 % |
    | Wednesday | 50 % |
    | Friday | 100 % |

    Rollback is a single flag flip; the old cluster stays warm until the following sprint.

    Open questions are tracked in the planning document, not in the team channel.

    """

    static var old: String { intro + oldSection + outro }
    static var new: String { intro + newSection + outro }

    /// One line per change: kind, the new text's first line, and the marked words.
    static func describe(_ changes: [TextChange], in new: String) -> [String] {
        let ns = new as NSString
        return changes.map { c in
            let lines = ns.substring(with: c.range).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
            let words = c.wordRanges.map { ns.substring(with: $0) }
            return "\(c.kind) \(lines.count) lines \(lines.first.map { "“\($0.prefix(40))”" } ?? "")"
                + (c.oldText.isEmpty ? "" : " old \(c.oldText.utf16.count)") + (words.isEmpty ? "" : " words \(words)")
        }
    }
}
