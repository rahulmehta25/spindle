.PHONY: app universal run demo test icon selftest

app:            ## Build build/Spindle.app (release, ad-hoc signed)
	scripts/build-app.sh

universal:      ## Build a universal (arm64 + x86_64) app
	scripts/build-app.sh --universal

run: app        ## Build and open the app
	open build/Spindle.app

demo: app       ## Run with a fake playing track (no player needed)
	SPINDLE_DEMO=1 build/Spindle.app/Contents/MacOS/Spindle

test:           ## Run the unit tests
	swift test

icon:           ## Regenerate Resources/AppIcon.icns
	swift scripts/make-icon.swift

selftest: app    ## Scripted walk through every 3D interaction; captures land in build/selftest
	SPINDLE_DEMO=1 SPINDLE_SELFTEST=$(CURDIR)/build/selftest build/Spindle.app/Contents/MacOS/Spindle
