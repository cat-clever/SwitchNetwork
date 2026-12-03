//
//  SwitchNetworkTests.swift
//  SwitchNetworkTests
//
//  Created by clever-cat on 2026/9/14.
//

import Foundation
import Testing
@testable import SwitchNetwork

struct SwitchNetworkTests {

    private func makeStatus(mode: InterfaceConfigurationMode = .dhcp,
                            ip: String? = "192.168.1.10",
                            mask: String? = "255.255.255.0",
                            gateway: String? = "192.168.1.1",
                            dns: [String] = []) -> InterfaceStatus {
        return InterfaceStatus(identifier: "en0",
                               displayName: "Ethernet",
                               serviceName: "Ethernet",
                               type: .ethernet,
                               isConnected: true,
                               currentIP: ip,
                               currentMask: mask,
                               currentGateway: gateway,
                               currentDNS: dns,
                               configurationMode: mode,
                               ssid: nil)
    }

    private func makeDHCPProfile(name: String,
                                 dnsMode: DNSMode = .automatic,
                                 dnsServers: [String] = [],
                                 routes: [Route] = []) -> Profile {
        return Profile(name: name,
                       interfaceIdentifier: "en0",
                       interfaceDisplayName: "Ethernet",
                       ipMode: .dhcp,
                       dnsMode: dnsMode,
                       dnsServers: dnsServers,
                       routes: routes)
    }

    @Test func dualDHCPPrefersSelectedProfile() {
        let first = makeDHCPProfile(name: "DHCP 1",
                                    routes: [Route(destination: "10.10.0.0", gateway: "192.168.1.1")])
        let second = makeDHCPProfile(name: "DHCP 2",
                                     routes: [Route(destination: "10.20.0.0", gateway: "192.168.1.254")])
        let status = makeStatus(mode: .dhcp)
        let candidates = [first, second]

        #expect(AppState.resolveCurrentProfile(for: status, in: candidates, selection: .automatic)?.id == first.id)
        #expect(AppState.resolveCurrentProfile(for: status, in: candidates, selection: .profile(first.id))?.id == first.id)
        #expect(AppState.resolveCurrentProfile(for: status, in: candidates, selection: .profile(second.id))?.id == second.id)
        // 已删除的 preferredID 应回退到第一个匹配项。
        #expect(AppState.resolveCurrentProfile(for: status, in: candidates, selection: .profile(UUID()))?.id == first.id)
    }

    @Test func nonMatchingPreferredProfileIsIgnored() {
        let dhcp = makeDHCPProfile(name: "DHCP")
        let manual = Profile(name: "Manual",
                             interfaceIdentifier: "en0",
                             interfaceDisplayName: "Ethernet",
                             ipMode: .manual,
                             ipAddress: "10.0.0.10",
                             subnetMask: "255.255.255.0",
                             gateway: "10.0.0.1")
        let manualStatus = makeStatus(mode: .manual, ip: "10.0.0.10", mask: "255.255.255.0", gateway: "10.0.0.1")

        let resolved = AppState.resolveCurrentProfile(for: manualStatus,
                                                      in: [dhcp, manual],
                                                      selection: .profile(dhcp.id))
        #expect(resolved?.id == manual.id)
    }

    @Test func automaticDNSDoesNotMatchManualDNS() {
        let autoDNS = makeDHCPProfile(name: "DHCP Auto DNS", dnsMode: .automatic)
        let manualDNS = makeDHCPProfile(name: "DHCP Manual DNS", dnsMode: .manual, dnsServers: ["223.5.5.5"])

        let statusWithManualDNS = makeStatus(mode: .dhcp, dns: ["223.5.5.5"])
        #expect(!statusWithManualDNS.matches(autoDNS))
        #expect(statusWithManualDNS.matches(manualDNS))
        #expect(AppState.resolveCurrentProfile(for: statusWithManualDNS,
                                               in: [autoDNS, manualDNS],
                                               selection: .automatic)?.id == manualDNS.id)

        let statusWithAutoDNS = makeStatus(mode: .dhcp, dns: [])
        #expect(statusWithAutoDNS.matches(autoDNS))
        #expect(!statusWithAutoDNS.matches(manualDNS))
    }

    @Test func duplicateManualProfilesWithDifferentRoutesRespectPreferredID() {
        let routeA = Route(destination: "172.16.1.0", gateway: "10.0.0.2")
        let routeB = Route(destination: "172.16.2.0", gateway: "10.0.0.3")
        let first = Profile(name: "Office A",
                            interfaceIdentifier: "en0",
                            interfaceDisplayName: "Ethernet",
                            ipMode: .manual,
                            ipAddress: "10.0.0.10",
                            subnetMask: "255.255.255.0",
                            gateway: "10.0.0.1",
                            routes: [routeA])
        let second = Profile(name: "Office B",
                             interfaceIdentifier: "en0",
                             interfaceDisplayName: "Ethernet",
                             ipMode: .manual,
                             ipAddress: "10.0.0.10",
                             subnetMask: "255.255.255.0",
                             gateway: "10.0.0.1",
                             routes: [routeB])
        let status = makeStatus(mode: .manual, ip: "10.0.0.10", mask: "255.255.255.0", gateway: "10.0.0.1")

        let resolved = AppState.resolveCurrentProfile(for: status,
                                                      in: [first, second],
                                                      selection: .profile(second.id))
        #expect(resolved?.id == second.id)
    }

    @Test func restoredToSystemSuppressesDHCPAutoDNSMatchOnly() {
        let dhcpAutoDNS = makeDHCPProfile(name: "DHCP Auto")
        let dhcpManualDNS = makeDHCPProfile(name: "DHCP Manual DNS", dnsMode: .manual, dnsServers: ["223.5.5.5"])
        let manual = Profile(name: "Manual",
                             interfaceIdentifier: "en0",
                             interfaceDisplayName: "Ethernet",
                             ipMode: .manual,
                             ipAddress: "10.0.0.10",
                             subnetMask: "255.255.255.0",
                             gateway: "10.0.0.1")
        let candidates = [dhcpAutoDNS, dhcpManualDNS, manual]

        let dhcpAutoStatus = makeStatus(mode: .dhcp, dns: [])
        #expect(AppState.resolveCurrentProfile(for: dhcpAutoStatus, in: candidates, selection: .none) == nil)

        let dhcpManualDNSStatus = makeStatus(mode: .dhcp, dns: ["223.5.5.5"])
        #expect(AppState.resolveCurrentProfile(for: dhcpManualDNSStatus, in: candidates, selection: .none)?.id == dhcpManualDNS.id)

        let manualStatus = makeStatus(mode: .manual, ip: "10.0.0.10", mask: "255.255.255.0", gateway: "10.0.0.1")
        #expect(AppState.resolveCurrentProfile(for: manualStatus, in: candidates, selection: .none)?.id == manual.id)
    }

    @Test func appSettingsActiveProfileIDsBackwardCompatibleAndRoundTrip() throws {
        let legacyJSON = Data(#"{"autoApplyEnabled":true}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decodedLegacy.activeProfileIDs.isEmpty)

        let id = UUID().uuidString
        let settings = AppSettings(activeProfileIDs: ["en0": id])
        let encoded = try JSONEncoder().encode(settings)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTripped.activeProfileIDs == ["en0": id])
    }

    @Test func staleRoutesWhenSwitchingProfiles() {
        let onlyInPrevious = Route(destination: "10.10.0.0", subnetMask: "255.255.255.0", gateway: "192.168.1.1")
        let sharedUnnormalized = Route(destination: "10.20.0.5", subnetMask: "255.255.255.0", gateway: "192.168.1.1")
        let sameNetworkDifferentGateway = Route(destination: "10.30.0.0", subnetMask: "255.255.255.0", gateway: "192.168.1.1")
        let duplicateInPrevious = Route(destination: "10.10.0.99", subnetMask: "255.255.255.0", gateway: "192.168.1.2")

        let previous = makeDHCPProfile(name: "DHCP 1",
                                       routes: [onlyInPrevious, sharedUnnormalized, sameNetworkDifferentGateway, duplicateInPrevious])

        let sharedNormalized = Route(destination: "10.20.0.0", subnetMask: "255.255.255.0", gateway: "192.168.1.1")
        let updatedGateway = Route(destination: "10.30.0.0", subnetMask: "255.255.255.0", gateway: "192.168.1.254")
        let onlyInTarget = Route(destination: "10.40.0.0", subnetMask: "255.255.255.0", gateway: "192.168.1.254")

        let target = makeDHCPProfile(name: "DHCP 2",
                                     routes: [sharedNormalized, updatedGateway, onlyInTarget])

        let stale = AppState.staleRoutes(switchingFrom: previous, to: target)
        #expect(stale.count == 1)
        #expect(stale.first?.id == onlyInPrevious.id)

        // 没有上一份配置或切换到同一份配置时，不应删除任何路由。
        #expect(AppState.staleRoutes(switchingFrom: nil, to: target).isEmpty)
        #expect(AppState.staleRoutes(switchingFrom: previous, to: previous).isEmpty)

        // 切换到无静态路由的配置时，应返回上一份配置去重后的全部静态路由。
        let emptyTarget = makeDHCPProfile(name: "DHCP Empty", routes: [])
        let staleAll = AppState.staleRoutes(switchingFrom: previous, to: emptyTarget)
        #expect(staleAll.map(\.normalizedNetwork) == ["10.10.0.0", "10.20.0.0", "10.30.0.0"])
    }
}
