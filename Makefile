APP := build/Rejig.app
# A real identity keeps the Accessibility grant across rebuilds; ad-hoc ("-")
# signatures change with every build and macOS asks again. Prefers a Developer
# ID, then any other signing identity, then a self-signed "Rejig Local Code
# Signing" cert (Scripts/make-local-signing-cert.sh creates one); self-signed
# certs don't pass find-identity's policy check, so match by name.
SIGN_ID ?= $(shell security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $$2; exit}')
ifeq ($(strip $(SIGN_ID)),)
SIGN_ID := $(shell security find-identity -v -p codesigning | awk -F'"' '/./ {print $$2; exit}')
endif
ifeq ($(strip $(SIGN_ID)),)
SIGN_ID := $(shell security find-certificate -c "Rejig Local Code Signing" >/dev/null 2>&1 && echo "Rejig Local Code Signing")
endif

.PHONY: app test smoke awkward install uninstall clean icon notarize release

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	cp .build/release/rejig $(APP)/Contents/MacOS/rejig
	cp Info.plist $(APP)/Contents/Info.plist
	mkdir -p $(APP)/Contents/Resources
	cp Resources/AppIcon.icns Resources/Assets.car $(APP)/Contents/Resources/
	codesign --force --options runtime --sign "$(if $(SIGN_ID),$(SIGN_ID),-)" $(APP)

# Redraws the icon's layers from Scripts/icon.swift and compiles Resources/AppIcon.icon
# (an Icon Composer document) into Assets.car, plus AppIcon.icns for macOS before 26.
icon:
	mkdir -p build
	swift Scripts/icon.swift Resources/AppIcon.icon/Assets/front.png front
	swift Scripts/icon.swift Resources/AppIcon.icon/Assets/under.png under
	xcrun actool Resources/AppIcon.icon --compile Resources --app-icon AppIcon --platform macosx \
		--minimum-deployment-target 13.0 --output-partial-info-plist build/icon.plist >/dev/null

# For sharing: Apple checks the build so Gatekeeper opens it on other Macs.
# Credentials: a keychain profile (once: xcrun notarytool store-credentials rejig --team-id <team>),
# or an App Store Connect key: make notarize NOTARY="--key <p8> --key-id <id> --issuer <uuid>"
NOTARY ?= --keychain-profile rejig
notarize: app
	ditto -c -k --keepParent $(APP) build/Rejig.zip
	xcrun notarytool submit build/Rejig.zip $(NOTARY) --wait
	xcrun stapler staple $(APP)
	ditto -c -k --keepParent $(APP) build/Rejig.zip

# The version in Info.plist, notarized, as a GitHub release; then the tap's job moves the cask to it.
VERSION = $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
release: notarize
	gh release create v$(VERSION) build/Rejig.zip --target "$$(git rev-parse HEAD)" --generate-notes
	gh workflow run bump-formulae.yml -R adrianmross/homebrew-tap

test:
	swift test

# Against the installed, running app: every window command on a practice window.
smoke:
	Scripts/smoke.sh

# typical situations with windows that misbehave on purpose, on the agent screen
awkward:
	swift build
	python3 Scripts/awkward.py

install: app
	-pkill -x rejig && sleep 1
	mkdir -p ~/Applications
	rm -rf ~/Applications/Rejig.app
	cp -R $(APP) ~/Applications/
	mkdir -p ~/.local/bin
	ln -sf ~/Applications/Rejig.app/Contents/MacOS/rejig ~/.local/bin/rejig
	open -g ~/Applications/Rejig.app

uninstall:
	-pkill -x rejig && sleep 1
	-tccutil reset Accessibility com.adrianmross.rejig
	rm -rf ~/Applications/Rejig.app ~/.local/bin/rejig

clean:
	rm -rf .build build
