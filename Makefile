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

SIGN = $(if $(SIGN_ID),$(SIGN_ID),-)
# Local (self-signed, ad-hoc) identities have no Team ID, so the hardened
# runtime's same-team check rejects even our own Sparkle.framework; local
# builds carry disable-library-validation, Developer ID builds don't need it.
ENT = $(if $(filter Developer ID%,$(SIGN)),,--entitlements Rejig.entitlements)
SPARKLE = $(APP)/Contents/Frameworks/Sparkle.framework
TOOLS = .build/artifacts/sparkle/Sparkle/bin

.PHONY: app test smoke awkward install uninstall clean icon notarize changelog notes release

# what App Intents' processor reads afterwards: see Scripts/app-intents.sh
CONST = -Xswiftc -emit-const-values -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file \
	-Xswiftc -Xfrontend -Xswiftc $(CURDIR)/Scripts/app-intents.json

app:
	swift build -c release $(CONST)
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS
	# swift build marks it as made with macOS 13's SDK, and macOS then draws the app in its old style
	vtool -set-build-version macos 13.0 $(shell xcrun --sdk macosx --show-sdk-version) -replace \
		-output $(APP)/Contents/MacOS/rejig .build/release/rejig
	cp Info.plist $(APP)/Contents/Info.plist
	mkdir -p $(APP)/Contents/Resources
	cp Resources/AppIcon.icns Resources/Assets.car THIRD-PARTY.md CHANGELOG.md $(APP)/Contents/Resources/
	Scripts/app-intents.sh $(APP)
	mkdir -p $(APP)/Contents/Frameworks
	cp -R .build/release/Sparkle.framework $(APP)/Contents/Frameworks/
	install_name_tool -add_rpath @executable_path/../Frameworks $(APP)/Contents/MacOS/rejig
	# Sparkle's helpers are signed inside out, as its documentation orders, then the app around them
	for f in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app ""; do \
		codesign --force --options runtime --sign "$(SIGN)" $(SPARKLE)/Versions/B/$$f || exit 1; done
	codesign --force --options runtime $(ENT) --sign "$(SIGN)" $(APP)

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
notarize: notes app
	ditto -c -k --keepParent $(APP) build/Rejig.zip
	xcrun notarytool submit build/Rejig.zip $(NOTARY) --wait
	xcrun stapler staple $(APP)
	rm -rf build/feed && mkdir -p build/feed
	ditto -c -k --keepParent $(APP) build/feed/Rejig.zip
	cp build/notes.md build/feed/Rejig.md
	# the feed Sparkle reads: signed with the key generate_keys left in the login keychain
	$(TOOLS)/generate_appcast build/feed --embed-release-notes --download-url-prefix https://github.com/adrianmross/rejig/releases/download/v$(VERSION)/
	cp build/feed/Rejig.zip build/feed/appcast.xml build/

# The version in Info.plist, notarized, as a GitHub release with its section of CHANGELOG.md
# as the notes; then the tap's job moves the cask to it.
VERSION = $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
changelog:
	Scripts/changelog.sh draft $(VERSION)

notes:
	mkdir -p build
	Scripts/changelog.sh notes $(VERSION) > build/notes.md

release: notarize
	cat build/notes.md Resources/install.md > build/release.md
	gh release create v$(VERSION) build/Rejig.zip build/appcast.xml --target "$$(git rev-parse HEAD)" --notes-file build/release.md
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
