.PHONY: check lint package trials

check: lint package trials

lint:
	swiftlint lint --strict
	git ls-files -z -- '*.sh' '*.bash' | xargs -0 -r shellcheck

package:
	swift test
	swift build -c release

# These executables live outside SwiftPM and each has its own @main.
typecheck = swiftc -typecheck -swift-version 6 -warnings-as-errors -whole-module-optimization -package-name skynoob
trials:
	node --check Tests/GPTTrial.mjs
	node --check Tests/ModelLatencyReport.mjs
	$(typecheck) -parse-as-library Tests/RefreshTrial.swift
	$(typecheck) -D GPT_TRIAL Sources/Agent/*.swift Tests/EffectTrial.swift Tests/GPTTrial.swift
	$(typecheck) -D LIVE_COORDINATES Sources/Agent/*.swift Tests/LiveTrial.swift Tests/EffectTrial.swift
	$(typecheck) -D REFERENCE_TRIAL Sources/Agent/*.swift Tests/LiveTrial.swift Tests/ReferenceTrial.swift
	@set -e; for file in Tests/*.swift; do \
		case "$$file" in Tests/GPTTrial.swift|Tests/ReferenceTrial.swift|Tests/RefreshTrial.swift) continue ;; esac; \
		echo "Checking $$file"; \
		$(typecheck) Sources/Agent/*.swift "$$file"; \
	done
