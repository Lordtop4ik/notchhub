import Foundation
import Testing
@testable import NotchHub

@Test func ipsKeepsOrderedStackAndDropsPrivateFields() throws {
    let source = #"""
    {"app_name":"NotchHub","private":"secret"}
    {"pid":42,"procName":"NotchHub","procPath":"/Users/secret","cpuType":"ARM-64",
    "bundleInfo":{"CFBundleIdentifier":"local.notchhub.app","CFBundleVersion":"3","CFBundleShortVersionString":"1.0.2"},
    "threads":[{"triggered":true,"frames":[{"imageIndex":0,"imageOffset":16,"symbol":"secret"},
    {"imageIndex":1,"imageOffset":4},{"imageIndex":12345}]}],
    "usedImages":[{"base":4096,"size":128,"name":"NotchHub","uuid":"12345678-2222-3333-4444-123456789012"},
    {"base":2048,"size":128,"name":"secret","uuid":"12345678-2222-3333-4444-123456789013"}],
    "exception":{"type":"EXC_BREAKPOINT","value":"secret"}}
    """#
    let raw = Data(source.utf8)
    #expect(CrashReport.sanitize(raw, pid: 1, crumbs: [], date: Date()) == nil)
    let data = try #require(CrashReport.sanitize(raw, pid: 42, crumbs: ["launch", "secret"], date: Date()))
    let json = String(decoding: data, as: UTF8.self)
    #expect(!json.contains("secret"))
    #expect(json.contains("launch"))
    let object = try JSONSerialization.jsonObject(with: data) as? NSDictionary
    let values = try #require(object?.value(forKeyPath: "exception.values") as? [NSDictionary])
    let frames = try #require(values.first?.value(forKeyPath: "stacktrace.frames") as? [[String: Any]])
    #expect(frames.compactMap { $0["instruction_addr"] as? String } == ["0x804", "0x1010"])
}
