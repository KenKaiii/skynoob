import ApplicationServices
import AVFoundation
import Foundation
import Testing
@testable import Agent

struct PermissionTests {
    @Test func accessibilityValuesMustMatchTheRequestedType() throws {
        let element = AXUIElementCreateSystemWide()
        var point = CGPoint(x: 8, y: 13)
        let position = try #require(AXValueCreate(.cgPoint, &point))
        #expect(AXUIElement.checkedAttribute(element, as: AXUIElement.self) == element)
        #expect(AXUIElement.checkedAttribute(position, as: AXValue.self) != nil)
        #expect(AXUIElement.checkedAttribute(position, as: AXUIElement.self) == nil)
        #expect(AXUIElement.checkedAttribute(element, as: AXValue.self) == nil)
        #expect(AXUIElement.checkedAttribute("title" as CFString, as: AXUIElement.self) == nil)
    }

    @Test func controlChecksNeverPromptAndPickUpSettingsChanges() {
        var prompted = [Bool]()
        var allowed = false
        func check(_ options: CFDictionary?) -> Bool {
            prompted.append((options as? [String: Bool])?["AXTrustedCheckOptionPrompt"] ?? true)
            return allowed
        }
        #expect(!Permissions.canControl(check))
        #expect(!Permissions.canControl(check))
        allowed = true
        #expect(Permissions.canControl(check))
        allowed = false
        #expect(!Permissions.canControl(check))
        #expect(prompted == [false, false, false, false])
    }

    @Test func onlyUndecidedMicrophoneRequestsAccess() async {
        var requests = 0
        for state: AVAuthorizationStatus in [.notDetermined, .authorized, .authorized, .denied, .restricted] {
            let accepted = await Permissions.microphone(state) { requests += 1; return true }
            #expect(accepted == (state == .authorized || state == .notDetermined))
        }
        #expect(requests == 1)
    }
}

extension PermissionTests {
    @Test func captureRequiresExplicitConsentAndLiveGrant() {
        var prompts = 0
        var granted = false
        func check(_ request: Bool) -> Bool {
            Permissions.screen(request: request, check: { granted }, prompt: { prompts += 1; return true })
        }
        #expect(!check(false))
        #expect(prompts == 0)
        #expect(!check(true))
        granted = true
        #expect(check(true))
        #expect(prompts == 1)
        granted = false
        #expect(!check(false))
    }
}

extension PermissionTests {
    @Test func restartNeverReplaysARequestOrAssumesAGrant() throws {
        let name = "test.screen.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        let access = ScreenAccess(defaults: defaults)
        var prompts = 0
        access.enable(allowRequest: false, check: { false }, prompt: { prompts += 1; return true })
        #expect(prompts == 0)
        access.enable(allowRequest: true, check: { false }, prompt: { prompts += 1; return true })
        let restarted = ScreenAccess(defaults: try #require(UserDefaults(suiteName: name)))
        restarted.enable(allowRequest: true, check: { false }, prompt: { prompts += 1; return true })
        #expect(prompts == 1)
        #expect(!restarted.enabled(check: { false }))
        #expect(restarted.enabled(check: { true }))
        restarted.disable()
        #expect(!access.enabled(check: { true }))
        access.enable(allowRequest: true, check: { true }, prompt: { prompts += 1; return true })
        #expect(restarted.enabled(check: { true }))
        #expect(!restarted.enabled(check: { false }))
        #expect(prompts == 1)
    }
    @Test func displayReuseNeverCrossesScopeOrGeometry() {
        let a = WindowKey(pid: 2, id: 7, bounds: CGRect(x: -900, y: 0, width: 900, height: 640))
        let b = WindowKey(pid: 8, id: 7, bounds: a.bounds)
        #expect(ScreenFeed.sameDisplay(a, b, display: 7))
        #expect(!ScreenFeed.sameDisplay(a, b, display: nil))
        #expect(!ScreenFeed.sameDisplay(a, b, display: 8))
        #expect(!ScreenFeed.sameDisplay(a, WindowKey(pid: 8, id: 7, bounds: .zero), display: 7))
    }
}
