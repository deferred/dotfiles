import Testing
@testable import UniversalControlCore

@Test
func resolvesTheHomebrewPathWithoutInteractivePATH() {
    let path = YabaiExecutable.resolve(environment: [:]) { candidate in
        candidate == "/opt/homebrew/bin/yabai"
    }

    #expect(path == "/opt/homebrew/bin/yabai")
}

@Test
func honorsAnExplicitYabaiOverride() {
    let path = YabaiExecutable.resolve(environment: ["UNIVERSAL_CONTROL_YABAI": "/custom/yabai"]) { _ in
        Issue.record("the executable probe should not run for an explicit override")
        return false
    }

    #expect(path == "/custom/yabai")
}
