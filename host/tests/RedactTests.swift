import Foundation

// Stage-0 probe output must carry structure only: no titles, values, descriptions or custom labels.
enum RedactTests {
    static func run() throws {
        let row = ProbeNode(role: "AXRow", subrole: "AXTableRow",
                            attributeNames: ["AXRole", "AXValue", "합성-속성"],
                            actionNames: ["AXPress", "Name:합성-답장\nTarget:0x0\nSelector:(null)"],
                            frame: CGRect(x: 10.4, y: 20.6, width: 300, height: 48.5),
                            flags: ["AXSelected": false],
                            title: "합성-비밀", value: "합성-본문", description: "합성-설명", children: [])
        let window = ProbeNode(role: "AXWindow", subrole: "AXStandardWindow", attributeNames: ["AXRole"],
                               actionNames: [], frame: nil, flags: [:],
                               title: "합성-창", value: nil, description: nil, children: [row])
        let json = String(decoding: try JSONEncoder().encode(summarize(window)), as: UTF8.self)
        for secret in ["합성-비밀", "합성-본문", "합성-설명", "합성-답장", "합성-속성", "합성-창"] {
            ParserTests.check(!json.contains(secret), "probe redacts \(secret.count)-char secret")
        }
        ParserTests.check(json.contains("\"AXRow\""), "probe keeps roles")
        ParserTests.check(json.contains("\"AXPress\""), "probe keeps standard actions")
        ParserTests.check(json.contains("\"custom\""), "probe marks custom names")
        ParserTests.check(json.contains("\"hasTitle\":true"), "probe reports title presence")
        ParserTests.check(json.contains("[10,21,300,49]"), "probe rounds frames")
    }
}
