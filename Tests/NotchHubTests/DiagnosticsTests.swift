import Foundation
import Testing
@testable import NotchHub

@MainActor
@Test func analyticsRespectsOptOutAndPersistsInstallationIdentity() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    func make() -> Diagnostics {
        Diagnostics(defaults: defaults, config: ["PostHogKey": "phc_test"])
    }
    func identity(_ client: Diagnostics) throws -> String {
        let data = try #require(client.analyticsPayload(.tray_add))
        let json = try #require(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        #expect(json["event"] as? String == "tray_add")
        let props = try #require(json["properties"] as? NSDictionary)
        #expect(props["$process_person_profile"] as? Bool == false)
        #expect(props["$geoip_disable"] as? Bool == true)
        #expect(props["id_scope"] as? String == "installation")
        #expect(props["is_owner"] as? Bool == defaults.bool(forKey: "nh.analyticsOwner"))
        return try #require(props["distinct_id"] as? String)
    }
    let client = make()
    #expect(client.enabled("nh.crashes"))
    #expect(Diagnostics(defaults: defaults, config: [:]).analyticsPayload(.launch) == nil)
    let id = try identity(client)
    #expect(try identity(client) == id)
    defaults.set(true, forKey: "nh.analyticsOwner")
    Diagnostics(defaults: defaults, config: [:]).start()
    #expect(try identity(make()) == id)
    client.set(false, crash: false)
    #expect(defaults.string(forKey: "nh.installID") == nil)
    #expect(make().analyticsPayload(.launch) == nil)
    client.set(true, crash: false)
    #expect(try identity(client) != id)
}

@MainActor
@Test func diagnosticsStartPreservesExplicitChoices() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let keys = ["nh.crashes", "nh.analytics", "SUEnableAutomaticChecks"]
    Diagnostics(defaults: defaults, config: [:]).start()
    for key in keys {
        #expect(defaults.bool(forKey: key))
        defaults.set(false, forKey: key)
    }
    let client = Diagnostics(defaults: defaults, config: ["PostHogKey": "phc_test"])
    client.start()
    for key in keys { #expect(!defaults.bool(forKey: key)) }
    #expect(client.analyticsPayload(.crash_detected) == nil)
    client.set(true, crash: false)
    #expect(client.analyticsPayload(.crash_detected) == nil)
    client.set(true, crash: true)
    #expect(client.analyticsPayload(.crash_detected) != nil)
}
