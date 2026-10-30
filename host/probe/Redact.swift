import Foundation
import CoreGraphics

// Structure-only view of an accessibility node. Text fields exist so the probe can match
// elements internally, but summarize() never copies them into its output.
struct ProbeNode {
    var role: String
    var subrole: String?
    var attributeNames: [String]
    var actionNames: [String]
    var frame: CGRect?
    var flags: [String: Bool]
    var title: String?
    var value: String?
    var description: String?
    var children: [ProbeNode]
}

struct ProbeSummary: Encodable {
    let role: String
    let subrole: String?
    let attributes: [String]
    let actions: [String]
    let frame: [Int]?
    let flags: [String: Bool]
    let hasTitle: Bool
    let hasValue: Bool
    let hasDescription: Bool
    let childCount: Int
    let children: [ProbeSummary]
}

// Standard AX names are fixed API vocabulary. Anything else may be an app label, so it is masked.
func probeName(_ name: String) -> String {
    name.range(of: "\\AAX[A-Za-z]{1,60}\\z", options: .regularExpression) != nil ? name : "custom"
}

func summarize(_ node: ProbeNode) -> ProbeSummary {
    ProbeSummary(role: probeName(node.role),
                 subrole: node.subrole.map(probeName),
                 attributes: node.attributeNames.map(probeName),
                 actions: node.actionNames.map(probeName),
                 frame: node.frame.map { [Int($0.minX.rounded()), Int($0.minY.rounded()), Int($0.width.rounded()), Int($0.height.rounded())] },
                 flags: Dictionary(uniqueKeysWithValues: node.flags.map { (probeName($0.key), $0.value) }),
                 hasTitle: !(node.title ?? "").isEmpty,
                 hasValue: !(node.value ?? "").isEmpty,
                 hasDescription: !(node.description ?? "").isEmpty,
                 childCount: node.children.count,
                 children: node.children.map(summarize))
}
