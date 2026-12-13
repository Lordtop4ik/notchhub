import Foundation
import Testing
@testable import NotchHub

@MainActor
@Test func analyticsRespectsOptOutAndLimitsIdentityToOneLaunch() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    func make() -> Diagnostics {
        Diagnostics(defaults: defaults, config: ["PostHogKey": "phc_test"])
    }
    func session(_ client: Diagnostics) throws -> String {
        let data = try #require(client.analyticsPayload(.tray_add))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        #expect(json["event"] as? String == "tray_add")
        let props = try #require(json["properties"] as? NSDictionary)
        #expect(props["$process_person_profile"] as? Bool == false)
        #expect(props["$geoip_disable"] as? Bool == true)
        return try #require(props["distinct_id"] as? String)
    }
    let client = make()
    #expect(client.enabled("nh.crashes"))
    #expect(Diagnostics(defaults: defaults, config: [:]).analyticsPayload(.launch) == nil)
    let id = try session(client)
    #expect(try session(client) == id)
    #expect(try session(make()) != id)
    #expect(defaults.string(forKey: "nh.installID") == nil)
    client.set(false, crash: false)
    #expect(make().analyticsPayload(.launch) == nil)
    client.set(true, crash: false)
    #expect(try session(client) != id)
}
