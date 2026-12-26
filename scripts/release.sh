#!/usr/bin/env bash
#
# release.sh — build a production Crema.app, package it as Crema.dmg, and regenerate
# the Sparkle appcast. Usage: ./scripts/release.sh <version>   (e.g. ./scripts/release.sh 1.0.0)
#
# Signing modes, by CREMA_SIGN_IDENTITY: unset = the "Developer ID Application" cert in the
# keychain, which is what ships (sign + notarize + staple, via the CREMA_NOTARY_PROFILE
# keychain profile, default "CremaNotary"). Set but empty (CREMA_SIGN_IDENTITY=) = ad-hoc
# (local/testing). Any other identity = self-signed: a stable code identity, but not
# notarized (Apple only notarizes Developer ID), so Gatekeeper refuses it at first launch.
#
# Identity builds (self-signed or Developer ID) also re-sign the nested Sparkle code with
# our identity and regenerate docs/appcast.xml; ad-hoc is a throwaway test build and does
# neither. The script never commits — publishing the appcast (a push to main, which
# GitHub Pages serves from /docs) is a printed next step, not an action here.
#
# Dependencies: full Xcode; create-dmg optional (hdiutil fallback); the Developer ID
# path needs the cert + notary profile; the appcast needs the Sparkle EdDSA private key in
# the Keychain (generate_appcast reads it on its own). See docs/RELEASE-GUIDE.md.

set -euo pipefail

# Output helpers

if [[ -t 1 ]]; then
    BOLD=$'\033[1m'; RED=$'\033[31m'; GREEN=$'\033[32m'; BLUE=$'\033[34m'; RESET=$'\033[0m'
else
    BOLD=''; RED=''; GREEN=''; BLUE=''; RESET=''
fi

step() { printf '%s==>%s %s\n' "$BLUE$BOLD" "$RESET$BOLD" "$*$RESET"; }
info() { printf '    %s\n' "$*"; }
fail() { printf '%sError:%s %s\n' "$RED$BOLD" "$RESET" "$*" >&2; exit 1; }

# Locate the repo (works from any CWD)

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
PROJECT="$REPO_ROOT/Crema.xcodeproj"
[[ -d "$PROJECT" ]] || fail "Crema.xcodeproj not found at $PROJECT — is this the Crema repo?"

# Argument: version

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    printf 'Usage: %s <version>\n  e.g. %s 1.0.0\n' "$0" "$0"
    exit 0
fi

VERSION="${1:-}"
[[ -n "$VERSION" ]] || fail "Missing version. Usage: ./scripts/release.sh <version>  (e.g. 1.0.0)"
VERSION="${VERSION#v}"   # tolerate a leading "v"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
    || fail "Version must be MAJOR.MINOR.PATCH (e.g. 1.0.0), got: '$VERSION'"
TAG="v$VERSION"

# Build number (CFBundleVersion), derived from the semver: BUILD = MAJOR*10000 + MINOR*100 + PATCH
# (1.1.1 -> 10101, 1.2.0 -> 10200). Sparkle compares sparkle:version, which comes from
# CFBundleVersion; the project ships a static CURRENT_PROJECT_VERSION = 1, so without a stamp every
# build reports version 1 and no update ever fires. This scheme is deterministic (auditable
# straight from the tag — nothing to remember to bump), monotonic while the semver climbs, and
# always > 1 (above every build shipped so far). Corollary: re-releasing the SAME marketing version
# reuses the same build number, so Sparkle sees no update — a re-release needs a patch bump.
# Invariant: each component must stay < 100, or the packing collides (1.0.100 and 1.1.0 both -> 10100),
# handing a legit bump the same CFBundleVersion as an earlier release and blinding Sparkle to the update
# — the same failure as re-releasing, but triggered by a valid climb. Guarded below; widen the field
# multipliers here if a component ever legitimately needs to reach 100.
IFS='.' read -r VMAJOR VMINOR VPATCH <<<"$VERSION"
(( 10#$VMINOR < 100 && 10#$VPATCH < 100 )) \
    || fail "Version $VERSION has a minor or patch >= 100; the build-number scheme (MAJOR*10000 + MINOR*100 + PATCH) collides there (e.g. 1.0.100 and 1.1.0 both map to 10100). Widen the field multipliers in release.sh before shipping this version."
BUILD_NUMBER=$(( 10#$VMAJOR * 10000 + 10#$VMINOR * 100 + 10#$VPATCH ))   # 10# forces base-10 (guards a leading zero)

# Toolchain

# `xcodebuild archive` needs full Xcode; the CLT alone cannot archive. If only the
# CLT is active, point DEVELOPER_DIR at Xcode.app for this process.
step "Checking toolchain"
CURRENT_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ "$CURRENT_DEV_DIR" == *"Xcode"*"/Developer"* ]]; then
    export DEVELOPER_DIR="$CURRENT_DEV_DIR"
elif [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    info "Command Line Tools are active; using /Applications/Xcode.app for this build."
else
    fail "Full Xcode is required (the Command Line Tools alone cannot archive).
    Install Xcode, then either run 'sudo xcode-select -s /Applications/Xcode.app'
    or place it at /Applications/Xcode.app."
fi
xcodebuild -version >/dev/null 2>&1 || fail "xcodebuild is not usable under DEVELOPER_DIR=$DEVELOPER_DIR"
info "Xcode: $(xcodebuild -version | head -1)  ·  DEVELOPER_DIR=$DEVELOPER_DIR"

USE_CREATE_DMG=1
command -v create-dmg >/dev/null 2>&1 || USE_CREATE_DMG=0

# Paths

APP_NAME="Crema.app"
DMG_NAME="Crema.dmg"                       # fixed name: matches releases/latest/download/Crema.dmg and the README
VOL_NAME="Crema"
BUILD_DIR="$REPO_ROOT/build/release"       # under gitignored build/
ARCHIVE="$BUILD_DIR/Crema.xcarchive"
DMG_SRC="$BUILD_DIR/dmg-src"               # holds only Crema.app for packaging
BUILD_LOG="$BUILD_DIR/xcodebuild.log"
DMG_OUT="$REPO_ROOT/$DMG_NAME"
DMG_VERSIONED="$REPO_ROOT/Crema-$VERSION.dmg"   # byte-identical copy of Crema.dmg; the appcast enclosure asset
STAGING_DIR="$REPO_ROOT/build/appcast-staging"  # holds ONLY the new dmg so generate_appcast emits a one-item feed
APPCAST="$REPO_ROOT/docs/appcast.xml"           # versioned; regenerated here, published by a push to main (Pages serves /docs)

# Signing mode: unset = Developer ID + notarize; set but empty = ad-hoc; an identity not starting with "Developer ID Application" = self-signed (sign only).
# The default is the certificate's kind, not its full name: codesign matches a substring, and aborts as ambiguous if the keychain holds two.
# NOTARY_PROFILE is a notarytool keychain profile created once out of band; no secret lives here.
SIGN_IDENTITY="${CREMA_SIGN_IDENTITY-Developer ID Application}"
NOTARY_PROFILE="${CREMA_NOTARY_PROFILE:-CremaNotary}"
ENTITLEMENTS="$REPO_ROOT/Crema.entitlements"
SELF_SIGNED_ENTITLEMENTS="$REPO_ROOT/Crema-SelfSigned.entitlements"

# Release gate — identity builds only
#
# Ad-hoc is documented at the top as a throwaway test build, so it skips all of
# this: these checks exist to protect what ships, and gating a local smoke build
# on a clean tree is how a guard earns itself a comment-out. Runs before the clean
# step so a rejected release does not first delete the previous dmg.
if [[ -n "$SIGN_IDENTITY" ]]; then
    step "Release gate ($TAG)"

    git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1 \
        || fail "Not a git repository. An identity build is something users install; it must be reproducible from a commit."

    # A dirty tree ships code that exists in no commit: the tag would point at
    # something other than what the dmg contains, and nothing afterwards can tell
    # you which. Uncommitted work is also the classic way a debug hack reaches a
    # release build.
    if [[ -n "$(git -C "$REPO_ROOT" status --porcelain)" ]]; then
        git -C "$REPO_ROOT" status --short | sed 's/^/    /' >&2
        fail "Working tree is dirty (above). Commit or stash before releasing $TAG."
    fi

    # The build number is derived from the version, so re-releasing a version hands
    # Sparkle the same CFBundleVersion and no update ever fires — the corollary the
    # build-number comment above spells out. An existing tag is the cheapest way to
    # catch it before the dmg is built and published.
    if git -C "$REPO_ROOT" rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null 2>&1; then
        fail "Tag $TAG already exists. Its build number ($BUILD_NUMBER) is derived from the version, so re-releasing it leaves every existing install seeing no update. Bump the patch."
    fi

    # The stamp below overrides the project's MARKETING_VERSION for this build
    # only, so a project left behind made every Debug and CI build report a version
    # long since shipped, and a bug report from one names the wrong release. The
    # release is therefore cut from a commit whose project already says what it is.
    # The build number stays derived (nothing to bump there): only this one.
    PROJECT_VERSIONS="$(sed -n 's/^[[:space:]]*MARKETING_VERSION = \(.*\);$/\1/p' "$REPO_ROOT/Crema.xcodeproj/project.pbxproj" | sort -u)"
    [[ "$PROJECT_VERSIONS" == "$VERSION" ]] \
        || fail "The project's MARKETING_VERSION is '$(echo $PROJECT_VERSIONS)', not $VERSION. Set it to $VERSION in every build configuration and commit that before releasing."

    # A release does not pass through CI, so "CI still gates it" was never true of
    # what this script builds: a missing linter here would ship an unlinted commit.
    # The linters are therefore required, at the versions CI pins — read from
    # ci.yml, the one home of those numbers, because another version can pass a
    # tree CI rejects.
    CI_WORKFLOW="$REPO_ROOT/.github/workflows/ci.yml"
    ci_pin() {
        sed -n "s/^ *$1: \"\(.*\)\"$/\1/p" "$CI_WORKFLOW" | head -n 1
    }
    SWIFTLINT_PIN="$(ci_pin SWIFTLINT_VERSION)"
    SWIFTFORMAT_PIN="$(ci_pin SWIFTFORMAT_VERSION)"
    [[ -n "$SWIFTLINT_PIN" && -n "$SWIFTFORMAT_PIN" ]] \
        || fail "Could not read SWIFTLINT_VERSION / SWIFTFORMAT_VERSION from $CI_WORKFLOW; the gate needs CI's pins."

    command -v swiftlint >/dev/null 2>&1 \
        || fail "SwiftLint is not installed. Install $SWIFTLINT_PIN, the version CI pins: https://github.com/realm/SwiftLint/releases/tag/$SWIFTLINT_PIN"
    SWIFTLINT_HAVE="$(swiftlint version 2>/dev/null || true)"
    [[ "$SWIFTLINT_HAVE" == "$SWIFTLINT_PIN" ]] \
        || fail "SwiftLint is ${SWIFTLINT_HAVE:-unreadable}, CI pins $SWIFTLINT_PIN. Install that one: https://github.com/realm/SwiftLint/releases/tag/$SWIFTLINT_PIN"
    swiftlint lint --strict --quiet >/dev/null \
        || fail "SwiftLint (--strict) failed. Run 'swiftlint lint --strict' to see it."
    info "SwiftLint $SWIFTLINT_HAVE: clean"

    command -v swiftformat >/dev/null 2>&1 \
        || fail "SwiftFormat is not installed. Install $SWIFTFORMAT_PIN, the version CI pins: https://github.com/nicklockwood/SwiftFormat/releases/tag/$SWIFTFORMAT_PIN"
    SWIFTFORMAT_HAVE="$(swiftformat --version 2>/dev/null || true)"
    [[ "$SWIFTFORMAT_HAVE" == "$SWIFTFORMAT_PIN" ]] \
        || fail "SwiftFormat is ${SWIFTFORMAT_HAVE:-unreadable}, CI pins $SWIFTFORMAT_PIN. Install that one: https://github.com/nicklockwood/SwiftFormat/releases/tag/$SWIFTFORMAT_PIN"
    swiftformat --lint "$REPO_ROOT" >/dev/null 2>&1 \
        || fail "SwiftFormat found unformatted files. Run 'swiftformat .' to fix."
    info "SwiftFormat $SWIFTFORMAT_HAVE: clean"
    # The third CI gate, and the one this script had been missing. A release is the
    # only path out of this repository that does not pass through CI, so a catalog
    # broken here — an orphan key, a defaultValue that drifted from the code, a %@
    # lost in the pt-BR translation — became a signed, published DMG. Unlike the two
    # above it needs no external toolchain (python3 ships with the Command Line
    # Tools), so the skip branch is close to unreachable. Selftest first, exactly as
    # CI orders it: a checker that stopped checking prints the same "clean" a working
    # one does.
    if command -v python3 >/dev/null 2>&1; then
        python3 "$REPO_ROOT/scripts/check-catalog-selftest.py" >/dev/null \
            || fail "check-catalog selftest failed — the catalog checker is not checking. Run 'python3 scripts/check-catalog-selftest.py'."
        python3 "$REPO_ROOT/scripts/check-catalog.py" "$REPO_ROOT" >/dev/null \
            || fail "String catalog check failed. Run 'python3 scripts/check-catalog.py .' to see it."
        info "String catalog: clean"
    else
        info "python3 not found — catalog check skipped here (CI still gates it)."
    fi

    if [[ "${CREMA_SKIP_TESTS:-0}" == "1" ]]; then
        info "CREMA_SKIP_TESTS=1 — TEST SUITE SKIPPED. This dmg is not gated by tests."
    else
        step "Running the test suite (set CREMA_SKIP_TESTS=1 to bypass)"
        # The X's end the template: macOS mktemp fills only trailing X's, so a
        # suffix after them fixes the name, and the run after a failed gate
        # (whose log is kept) dies here on "File exists".
        GATE_LOG="$(mktemp "${TMPDIR:-/tmp}/crema-release-test.XXXXXX")"
        GATE_VERDICT_RE='Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed)'
        # The verdict is the summary line, never xcodebuild's exit: the target is
        # app-hosted, and the host's teardown can hang AFTER every test has
        # reported (AGENTS.md, "How to run"). In the foreground that hang is a
        # release that never finishes. So the run goes to the background and this
        # loop watches the log, as CI's "Build and test" step does: once the
        # verdict is in, xcodebuild gets 20 s to exit and is then killed; an exit
        # without a verdict, or no verdict within 20 minutes (a parked test), fails.
        xcodebuild test \
            -project "$PROJECT" \
            -scheme Crema \
            -configuration Debug \
            -destination 'platform=macOS' \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            CODE_SIGN_IDENTITY="" >"$GATE_LOG" 2>&1 &
        GATE_PID=$!
        GATE_VERDICT=''
        for _ in $(seq 1 1200); do
            GATE_VERDICT="$(grep -m1 -oE "$GATE_VERDICT_RE" "$GATE_LOG")" || true
            [[ -n "$GATE_VERDICT" ]] && break
            if ! kill -0 "$GATE_PID" 2>/dev/null; then
                # The exit can land between the grep above and this check.
                GATE_VERDICT="$(grep -m1 -oE "$GATE_VERDICT_RE" "$GATE_LOG")" || true
                break
            fi
            sleep 1
        done
        if [[ -n "$GATE_VERDICT" ]]; then
            for _ in $(seq 1 20); do kill -0 "$GATE_PID" 2>/dev/null || break; sleep 1; done
        fi
        if kill -0 "$GATE_PID" 2>/dev/null; then
            info "xcodebuild is still running ${GATE_VERDICT:+after the verdict }— killing it."
            kill "$GATE_PID" 2>/dev/null || true
            sleep 2
            kill -9 "$GATE_PID" 2>/dev/null || true
            # A process ending is not its children's (AGENTS.md G4): the test host
            # xcodebuild launched can outlive it, and with it the adapter the host
            # spawned. Both are matched on this project's Debug products path,
            # which the installed copy in /Applications never shares (a Debug
            # copy running from Xcode does, and goes with them).
            GATE_PRODUCTS="$(xcodebuild -project "$PROJECT" -scheme Crema -configuration Debug -showBuildSettings 2>/dev/null \
                | awk -F' = ' '/^ *BUILT_PRODUCTS_DIR = /{print $2; exit}')" || true
            if [[ -n "$GATE_PRODUCTS" ]]; then
                pkill -f "$GATE_PRODUCTS/Crema.app/Contents/" 2>/dev/null || true
            fi
        fi
        wait "$GATE_PID" 2>/dev/null || true
        if [[ "$GATE_VERDICT" == *passed ]]; then
            info "$GATE_VERDICT"
            rm -f "$GATE_LOG"
        else
            grep -E '✘|error:' "$GATE_LOG" | grep -v 'Connection' | sort -u | head -10 | sed 's/^/    /' >&2 || true
            fail "The test suite did not report a passing run (${GATE_VERDICT:-no verdict line}). Full log: $GATE_LOG"
        fi
    fi
fi

# Start clean so a stale archive, half-built .dmg, or a prior version's enclosure can't leak in.
step "Preparing a clean build ($TAG)"
rm -rf "$BUILD_DIR" "$STAGING_DIR"
rm -f "$DMG_OUT"
rm -f "$REPO_ROOT"/Crema-*.dmg   # stale version-named enclosures from earlier runs (Crema.dmg has no hyphen, kept)
mkdir -p "$BUILD_DIR"
info "Intermediates: $BUILD_DIR"

# 1. Archive (Release)

step "Archiving Crema in Release (this can take a few minutes)"
# MARKETING_VERSION stamps CFBundleShortVersionString; CURRENT_PROJECT_VERSION stamps
# CFBundleVersion (the number Sparkle compares) per build, off the semver above — the pbxproj
# keeps a static 1, so the stamp is what makes updates fire. Archive is unsigned; the app is
# signed after extraction, since a real code identity is what lets the grant stick.
if ! xcodebuild archive \
        -project "$PROJECT" \
        -scheme Crema \
        -configuration Release \
        -destination 'generic/platform=macOS' \
        -archivePath "$ARCHIVE" \
        MARKETING_VERSION="$VERSION" \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
        2>&1 | tee "$BUILD_LOG"; then
    fail "xcodebuild archive failed. See the log above (also saved at $BUILD_LOG)."
fi

APP_SRC="$ARCHIVE/Products/Applications/$APP_NAME"
[[ -d "$APP_SRC" ]] || fail "Build succeeded but $APP_NAME was not found at $APP_SRC."

# Version sanity-check: a mismatch means the project stopped deriving from MARKETING_VERSION.
# Identity builds fail on it, since the version users see would not be the tag's;
# an ad-hoc test build only warns.
BUILT_VERSION="$(defaults read "$APP_SRC/Contents/Info" CFBundleShortVersionString 2>/dev/null || echo '?')"
if [[ "$BUILT_VERSION" != "$VERSION" ]]; then
    [[ -z "$SIGN_IDENTITY" ]] \
        || fail "built app reports version $BUILT_VERSION, expected $VERSION — MARKETING_VERSION did not reach CFBundleShortVersionString."
    info "${RED}Warning:${RESET} built app reports version $BUILT_VERSION, expected $VERSION — reconcile before publishing."
else
    info "Built $APP_NAME reports version $BUILT_VERSION."
fi

# Build-number sanity-check: the stamp must land in CFBundleVersion, or Sparkle would compare the
# static 1 and never see an update. A mismatch means CURRENT_PROJECT_VERSION stopped feeding it.
BUILT_BUILD="$(defaults read "$APP_SRC/Contents/Info" CFBundleVersion 2>/dev/null || echo '?')"
if [[ "$BUILT_BUILD" != "$BUILD_NUMBER" ]]; then
    info "${RED}Warning:${RESET} built app reports build $BUILT_BUILD, expected $BUILD_NUMBER — reconcile before publishing."
else
    info "Built $APP_NAME reports build $BUILT_BUILD (from $VERSION)."
fi

# 2. Sign the app

step "Signing $APP_NAME"
rm -rf "$DMG_SRC"
mkdir -p "$DMG_SRC"
cp -R "$APP_SRC" "$DMG_SRC/$APP_NAME"
APP="$DMG_SRC/$APP_NAME"

# A code signature is what lets TCC anchor the Accessibility grant: an unsigned bundle
# has no identity, so the grant never applies. The two vendored Mach-O live in
# Contents/Resources, which a top-level codesign never reaches — sign them explicitly.
ADAPTER_DIR="$APP/Contents/Resources/mediaremote-adapter"
NESTED_MACHO=(
    "$ADAPTER_DIR/MediaRemoteAdapter.framework"
    "$ADAPTER_DIR/MediaRemoteAdapterTestClient"
)

if [[ -n "$SIGN_IDENTITY" ]]; then
    # Identity string picks the shape: "Developer ID Application …" = Developer ID (notarizable); any other non-empty = self-signed (sign only).
    [[ -f "$ENTITLEMENTS" ]] || fail "Entitlements file not found: $ENTITLEMENTS"
    security find-identity -v -p codesigning 2>/dev/null | grep -qF "$SIGN_IDENTITY" \
        || fail "Signing identity not in the keychain: '$SIGN_IDENTITY'. List them with: security find-identity -v -p codesigning
    For a local test build with no certificate, run with CREMA_SIGN_IDENTITY= (empty)."
    if [[ "$SIGN_IDENTITY" == "Developer ID Application"* ]]; then
        TIMESTAMP_FLAG=--timestamp   # Apple recommends a timestamp for Developer ID/notarization
        RUNTIME_FLAG="--options runtime"   # notarization requires hardened runtime; the real Team ID satisfies library validation
        APP_RUNTIME_FLAG="$RUNTIME_FLAG"
        APP_ENTITLEMENTS="$ENTITLEMENTS"
        info "Developer ID: $SIGN_IDENTITY"
    else
        TIMESTAMP_FLAG=--timestamp=none   # self-signed: a timestamp adds a network dependency with no Gatekeeper/notarization benefit
        # The app's own executable carries the hardened runtime, with library
        # validation turned off (Crema-SelfSigned.entitlements). The runtime is
        # what makes dyld ignore DYLD_* variables, closing code injection into
        # the process that holds the Accessibility grant; library validation is
        # off because it wants a matching Team ID on every non-platform library,
        # a self-signed cert has none, and the app would abort loading its own
        # Sparkle.framework ("different Team IDs"). Measured both ways
        # (docs/DECISIONS.md: self-signed-runtime-without-library-validation).
        # The nested code is re-signed with this identity but without the
        # runtime: it holds no grant. The residual, helpers that honour DYLD_*
        # variables, is recorded under AGENTS.md G14 (docs/KNOWN-GAPS.md).
        # codesign --verify never checks load policy; the launch smoke does.
        [[ -f "$SELF_SIGNED_ENTITLEMENTS" ]] || fail "Entitlements file not found: $SELF_SIGNED_ENTITLEMENTS"
        RUNTIME_FLAG=""
        APP_RUNTIME_FLAG="--options runtime"
        APP_ENTITLEMENTS="$SELF_SIGNED_ENTITLEMENTS"
        info "Self-signed: $SIGN_IDENTITY"
        info "Signing with a self-signed identity (stable code identity, Accessibility grant persists across releases)."
        info "Skipping notarization (Apple only notarizes Developer ID; Gatekeeper first-launch flow still applies)."
    fi
    # Sign inside-out; NEVER --deep with entitlements (mis-applies the app's options to nested code).

    # Sparkle (SPM, Release-only) embeds Sparkle.framework, and inside it ships an XPC pair, an
    # Autoupdate helper and Updater.app that the Sparkle project pre-signs ad-hoc under its own
    # identifier (no Team). They must carry OUR identity (plus the hardened runtime on the Developer
    # ID path; RUNTIME_FLAG is empty on the self-signed one), signed inside-out
    # BEFORE the framework bundle re-seals over them — otherwise Developer ID notarization rejects
    # the foreign/ad-hoc nested code and even --verify --strict trusts a stale seal. Paths below
    # pin Sparkle 2.11.1's layout (Versions/Current -> B); if Sparkle is upgraded, re-list them
    # from the built framework. Via Versions/Current so a version-letter bump doesn't matter.
    SPARKLE_FW="$APP/Contents/Frameworks/Sparkle.framework"
    if [[ -d "$SPARKLE_FW" ]]; then
        SPARKLE_CUR="$SPARKLE_FW/Versions/Current"
        SPARKLE_NESTED=(
            "$SPARKLE_CUR/XPCServices/Downloader.xpc"
            "$SPARKLE_CUR/XPCServices/Installer.xpc"
            "$SPARKLE_CUR/Autoupdate"
            "$SPARKLE_CUR/Updater.app"
        )
        for item in "${SPARKLE_NESTED[@]}"; do
            [[ -e "$item" ]] || fail "Expected Sparkle nested code missing: $item (did Sparkle's layout change?)"
            codesign --force $RUNTIME_FLAG $TIMESTAMP_FLAG --sign "$SIGN_IDENTITY" "$item" \
                || fail "codesign failed on Sparkle nested code: $item"
        done
    fi

    # Embedded frameworks/dylibs (Sparkle.framework today) — signed last of the nested code so its
    # seal covers the re-signed helpers above.
    if [[ -d "$APP/Contents/Frameworks" ]]; then
        while IFS= read -r -d '' item; do
            codesign --force $RUNTIME_FLAG $TIMESTAMP_FLAG --sign "$SIGN_IDENTITY" "$item" \
                || fail "codesign failed on: $item"
        done < <(find "$APP/Contents/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -print0)
    fi
    # The two vendored Mach-O in Contents/Resources, which a top-level codesign never reaches.
    for item in "${NESTED_MACHO[@]}"; do
        [[ -e "$item" ]] || fail "Expected nested binary missing: $item"
        codesign --force $RUNTIME_FLAG $TIMESTAMP_FLAG --sign "$SIGN_IDENTITY" "$item" \
            || fail "codesign failed on: $item"
    done
    codesign --force $APP_RUNTIME_FLAG $TIMESTAMP_FLAG \
        --entitlements "$APP_ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP" \
        || fail "codesign failed on $APP_NAME"
    codesign --verify --deep --strict --verbose=2 "$APP" \
        || fail "signature did not verify on $APP_NAME"

    # Signing CONSISTENCY across every Mach-O the process maps: dyld's
    # load-time policy (same authority/Team as the app, for non-platform code)
    # is NOT covered by --verify, which checks integrity of each signature in
    # isolation — a foreign or stale identity on one nested binary verifies
    # green and still refuses to load. Compare the leaf Authority + Team of
    # each component against the app's and fail loudly on any mismatch.
    step "Verifying signing consistency (the load-time check --verify does not make)"
    # awk consumes the whole stream on purpose: an early `exit` would SIGPIPE
    # codesign under `set -o pipefail` and abort the script with 141.
    sig_leaf() { codesign -dvv "$1" 2>&1 | awk -F= '/^Authority=/ && !done { print $2; done = 1 }'; }
    sig_team() { codesign -dvv "$1" 2>&1 | awk -F= '/^TeamIdentifier=/ && !done { print $2; done = 1 }'; }
    APP_LEAF="$(sig_leaf "$APP")"
    APP_TEAM="$(sig_team "$APP")"
    [[ -n "$APP_LEAF" ]] || fail "could not read the app's signing authority"
    CONSISTENCY_ITEMS=("${NESTED_MACHO[@]}")
    if [[ -d "$SPARKLE_FW" ]]; then
        # Through the REAL versioned path (readlink), never the Current
        # symlink: dyld maps Versions/B/Sparkle, so that exact binary is the
        # one whose identity matters.
        SPARKLE_REAL="$(readlink "$SPARKLE_FW/Versions/Current" || true)"
        [[ -n "$SPARKLE_REAL" ]] || fail "Sparkle.framework/Versions/Current is not a symlink — the framework layout was materialized by a broken copy; aborting."
        CONSISTENCY_ITEMS+=(
            "$SPARKLE_FW/Versions/$SPARKLE_REAL/Sparkle"
            "$SPARKLE_FW/Versions/$SPARKLE_REAL/XPCServices/Downloader.xpc"
            "$SPARKLE_FW/Versions/$SPARKLE_REAL/XPCServices/Installer.xpc"
            "$SPARKLE_FW/Versions/$SPARKLE_REAL/Autoupdate"
            "$SPARKLE_FW/Versions/$SPARKLE_REAL/Updater.app"
        )
    fi
    for item in "${CONSISTENCY_ITEMS[@]}"; do
        ITEM_LEAF="$(sig_leaf "$item")"
        ITEM_TEAM="$(sig_team "$item")"
        [[ "$ITEM_LEAF" == "$APP_LEAF" && "$ITEM_TEAM" == "$APP_TEAM" ]] \
            || fail "signing inconsistency: ${item#"$APP"/} carries '$ITEM_LEAF' (team '$ITEM_TEAM') but the app carries '$APP_LEAF' (team '$APP_TEAM') — dyld refuses this at LOAD even though --verify passes. Re-run; if it persists, the artifact layout changed."
    done
    info "All ${#CONSISTENCY_ITEMS[@]} nested binaries match the app: $APP_LEAF (team ${APP_TEAM:-none})"

    # The leaf certificate's SHA-256, for the Release body: a first install happens outside
    # Sparkle, so the EdDSA signature does not protect it, and Gatekeeper accepts any
    # developer's notarized app, not only this one. Published beside the DMG's digest, it is
    # what a person can check by hand.
    codesign -d --extract-certificates="$BUILD_DIR/signing-cert" "$APP" >/dev/null 2>&1 \
        || fail "could not extract the signing certificate from $APP_NAME"
    CERT_SHA256="$(shasum -a 256 "$BUILD_DIR/signing-cert0" | cut -d' ' -f1)"
    # The README publishes this fingerprint as the constant a first download is checked
    # against ("Verifying the download"); a release signed by any other certificate would
    # make that page tell people to refuse a genuine copy, so the two match or nothing ships.
    README_CERT_SHA256="$(grep -Eo '^[0-9a-f]{64}$' "$REPO_ROOT/README.md" | head -1 || true)"
    [[ "$README_CERT_SHA256" == "$CERT_SHA256" ]] \
        || fail "the signing certificate's SHA-256 ($CERT_SHA256) is not the one README.md publishes (${README_CERT_SHA256:-none}) — a new certificate means updating \"Verifying the download\" in the same release."

    if [[ "$SIGN_IDENTITY" == "Developer ID Application"* ]]; then
        info "Signed with Developer ID (hardened runtime + entitlements + timestamp)."
    else
        info "Signed self-signed (hardened runtime on the app, library validation off, no timestamp)."
    fi
else
    info "Ad-hoc signing $APP_NAME (CREMA_SIGN_IDENTITY is empty — local/testing build)."
    # --deep is fine for ad-hoc: no entitlements to mis-apply. The grant does not
    # survive rebuilds and Gatekeeper still prompts. No hardened runtime here: an
    # ad-hoc signature has no Team ID and this path applies no entitlements, so
    # library validation would make dyld refuse Sparkle.framework at launch.
    codesign --force --deep --sign - "$APP" \
        || fail "codesign (ad-hoc) failed on $APP_NAME."
    codesign --verify --deep --strict "$APP" \
        || fail "the ad-hoc signature did not verify on $APP_NAME."
    info "$(codesign -dvv "$APP" 2>&1 | grep -E '^Signature=' || echo 'Signature=adhoc')"
fi

# 3. Package into Crema.dmg

step "Packaging $DMG_NAME"
if [[ "$USE_CREATE_DMG" == "1" ]]; then
    info "Using create-dmg (drag-to-Applications layout)."
    # create-dmg may exit non-zero after writing the .dmg, so success is judged by the
    # file existing, not the exit code. Needs a desktop session (over SSH the Finder step fails).
    create-dmg \
        --volname "$VOL_NAME" \
        --window-pos 200 120 \
        --window-size 600 400 \
        --icon-size 128 \
        --icon "$APP_NAME" 150 190 \
        --hide-extension "$APP_NAME" \
        --app-drop-link 450 190 \
        --no-internet-enable \
        "$DMG_OUT" "$DMG_SRC" || true
    [[ -f "$DMG_OUT" ]] || fail "create-dmg did not produce $DMG_NAME. Re-run in a desktop session, or uninstall create-dmg to use the hdiutil fallback."
else
    info "create-dmg not found; using hdiutil fallback (plainer layout). For the nicer window: brew install create-dmg"
    # Stage the app next to an /Applications symlink, then image the folder (UDZO = compressed, read-only).
    ln -s /Applications "$DMG_SRC/Applications"
    hdiutil create \
        -volname "$VOL_NAME" \
        -srcfolder "$DMG_SRC" \
        -ov -format UDZO \
        "$DMG_OUT" >/dev/null || fail "hdiutil failed to create $DMG_NAME."
fi

[[ -f "$DMG_OUT" ]] || fail "Packaging finished but $DMG_OUT is missing."

# 4. Notarize + staple (Developer ID only)

if [[ "$SIGN_IDENTITY" == "Developer ID Application"* ]]; then
    # The .dmg needs a signature of its own: Apple notarizes an unsigned one and stapler
    # accepts it, but the Gatekeeper check below then refuses it ("no usable signature").
    # Signed before submitting, since signing changes the bytes the ticket is issued for.
    step "Signing $DMG_NAME"
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_OUT" || fail "codesign failed on $DMG_NAME"
    codesign --verify --strict "$DMG_OUT" || fail "signature did not verify on $DMG_NAME"

    # Notarize then staple the .dmg. The app copied to /Applications is notarized but
    # not stapled, so its first launch uses the online Gatekeeper check.
    # notarytool submit --wait exits 0 even when Invalid, so success = grep "status: Accepted".
    step "Notarizing $DMG_NAME (notarytool submit --wait — can take minutes)"
    NOTARY_OUT="$(xcrun notarytool submit "$DMG_OUT" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || true
    printf '%s\n' "$NOTARY_OUT" | sed 's/^/    /'
    grep -q "status: Accepted" <<<"$NOTARY_OUT" || fail "Notarization was not Accepted. Inspect the log with:
    xcrun notarytool log <submission-id> --keychain-profile \"$NOTARY_PROFILE\""

    step "Stapling $DMG_NAME"
    xcrun stapler staple "$DMG_OUT" || fail "stapler staple failed on $DMG_NAME"
    xcrun stapler validate "$DMG_OUT" || fail "stapler validate failed on $DMG_NAME"
    # Final Gatekeeper check, and a gate: a stapled dmg Gatekeeper denies is the
    # one artifact this path exists to prevent. spctl(8) exits 3 on a denial and
    # non-zero on any failure. The self-signed path never runs it: Gatekeeper does
    # not accept a self-signed certificate (docs/RELEASE-GUIDE.md), so the answer
    # there is a denial every time and carries no signal.
    SPCTL_STATUS=0
    SPCTL_OUT="$(spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_OUT" 2>&1)" || SPCTL_STATUS=$?
    printf '%s\n' "$SPCTL_OUT" | sed 's/^/    /'
    [[ "$SPCTL_STATUS" == 0 ]] \
        || fail "Gatekeeper did not accept $DMG_NAME (spctl exit $SPCTL_STATUS) — do NOT publish it. Expected \"accepted\" / \"Notarized Developer ID\"."
    info "Notarized + stapled."
fi

# 4.5 Launch smoke — the guard no static check can replace

# Install the app FROM THE FINAL DMG into a temp dir, run it, and require the
# process to survive ~5 s. This is the only stage that exercises dyld's
# LOAD-time policy (library validation, Team consistency): a bundle can pass
# codesign --verify --deep --strict on every component and still be
# unlaunchable — the self-signed + hardened-runtime combination, with library
# validation still on, shipped exactly that once (dyld: "mapping process and mapped file (non-platform)
# have different Team IDs"). Runs in EVERY mode, after the dmg is final
# (post-staple on Developer ID, since stapling rewrites the file).
step "Launch smoke (install from $DMG_NAME, must survive 5 s)"
SMOKE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/crema-launch-smoke.XXXXXX")"
SMOKE_MOUNT="$SMOKE_DIR/mnt"
mkdir -p "$SMOKE_MOUNT"
hdiutil attach "$DMG_OUT" -nobrowse -readonly -noautoopen -mountpoint "$SMOKE_MOUNT" >/dev/null \
    || fail "launch smoke: could not mount $DMG_NAME"
# The window between attach and detach is the one stretch of this script that
# leaves state on the release machine: anything that exits in here (a cp the
# errexit kills, a later guard's fail) would strand a mounted image under a temp
# dir the failure path deliberately keeps, and the next run's attach then meets
# the stale mountpoint. The trap unmounts on any exit; the normal path unmounts
# and disarms it, so a later failure does not retry a point already gone.
smoke_detach() {
    hdiutil detach "$SMOKE_MOUNT" >/dev/null 2>&1 || hdiutil detach "$SMOKE_MOUNT" -force >/dev/null 2>&1 || true
}
trap smoke_detach EXIT
cp -R "$SMOKE_MOUNT/$APP_NAME" "$SMOKE_DIR/$APP_NAME"
smoke_detach
trap - EXIT
# The raw executable, not `open`: same dyld load path, and the pid is ours to
# watch and kill without LaunchServices in the middle.
# Side effects on the release machine for these ~5 s: a second live Crema
# (same bundle id and identity — duplicated media-key tap, and duplicated
# suppression if the pref is on), reading the real UserDefaults; on a machine
# without the Accessibility grant it persists the has-seen-onboarding flag.
# Nothing reaches the artifact — the dmg is final and was mounted read-only.
"$SMOKE_DIR/$APP_NAME/Contents/MacOS/Crema" > "$SMOKE_DIR/launch.log" 2>&1 &
SMOKE_PID=$!
sleep 5
if kill -0 "$SMOKE_PID" 2>/dev/null; then
    kill "$SMOKE_PID" 2>/dev/null || true
    wait "$SMOKE_PID" 2>/dev/null || true
    # Killing the app is not killing what the app started. Crema spawns the
    # mediaremote-adapter as a long-lived perl child; it does NOT die with its
    # parent, launchd adopts it, and `rm -rf` below then deletes the bundle out
    # from under a process that keeps running until the machine reboots.
    # MEASURED on the release machine 2026-08-08: a smoke run from three minutes
    # earlier still had its adapter alive, streaming, against a bundle path that
    # no longer existed.
    #
    # Matched on the SMOKE_DIR path, which is a mktemp name and therefore cannot
    # collide with the adapter belonging to the author's real installed copy —
    # killing that one would take down the app they are using to test.
    pkill -f "${SMOKE_DIR}/${APP_NAME}/Contents/Resources/mediaremote-adapter" 2>/dev/null || true
    rm -rf "$SMOKE_DIR"
    info "Launch smoke passed: the installed app survived 5 s."
else
    SMOKE_STATUS=0; wait "$SMOKE_PID" 2>/dev/null || SMOKE_STATUS=$?
    pkill -f "${SMOKE_DIR}/${APP_NAME}/Contents/Resources/mediaremote-adapter" 2>/dev/null || true
    printf '%s\n' "----- launch.log (tail) -----" >&2
    tail -n 12 "$SMOKE_DIR/launch.log" >&2 || true
    fail "launch smoke FAILED: the app from $DMG_NAME died within 5 s (exit $SMOKE_STATUS).
    A dyld 'Library not loaded / different Team IDs' tail means a signing/load-policy
    problem the consistency check above should explain; do NOT publish this dmg.
    (Artifacts kept at $SMOKE_DIR for inspection.)"
fi

# 5. Regenerate the Sparkle appcast (identity builds only)

# Ad-hoc is a throwaway local build, so no appcast. A real release (self-signed or Developer ID)
# produces the enclosure and rewrites docs/appcast.xml. Runs AFTER notarize+staple: stapling
# rewrites the .dmg, so the EdDSA signature must be computed over the final bytes.
if [[ -n "$SIGN_IDENTITY" ]]; then
    # The enclosure carries the version in its name so its per-tag URL is unambiguous. It is a
    # byte-for-byte copy of Crema.dmg, which keeps the fixed name the README's latest-download
    # link needs — both get uploaded to the release, same bytes under two names.
    step "Preparing the appcast enclosure"
    cp "$DMG_OUT" "$DMG_VERSIONED"

    # generate_appcast / sign_update ship inside Sparkle's SPM artifact, which Xcode resolves under
    # THIS project's DerivedData (the archive above triggered the resolve). Located through
    # -showBuildSettings, never a glob over every project: generate_appcast reads the EdDSA private
    # key from the Keychain, so it must be the copy this project resolved, not whichever project on
    # the machine resolved one last (another version, or any fork whose package is named sparkle).
    PROJECT_PRODUCTS="$(xcodebuild -project "$PROJECT" -scheme Crema -showBuildSettings 2>/dev/null \
        | awk -F' = ' '/^ *BUILD_DIR = /{print $2; exit}')" || true
    SPARKLE_TOOLS="${PROJECT_PRODUCTS%/Build/Products}/SourcePackages/artifacts/sparkle/Sparkle/bin"
    find_sparkle_tool() {
        [[ -n "$PROJECT_PRODUCTS" && -x "$SPARKLE_TOOLS/$1" ]] && printf '%s' "$SPARKLE_TOOLS/$1"
    }
    # The assignment is split from its test on purpose, here and at the three
    # sites below: `set -e` aborts AT an assignment whose command substitution
    # fails, so the tool-not-found case would kill the script mute — throwing away
    # the message that says what to do about it. `|| true` keeps the empty value
    # and hands the verdict to the check.
    GENERATE_APPCAST="$(find_sparkle_tool generate_appcast)" || true
    [[ -n "$GENERATE_APPCAST" ]] || fail "generate_appcast not found in this project's DerivedData ($SPARKLE_TOOLS).
    Build Crema once (Xcode or 'xcodebuild build') so SPM resolves Sparkle, then re-run."

    # Staging holds ONLY the new dmg and no prior appcast, and the feed is written to a FRESH path
    # inside it — never straight to the committed docs/appcast.xml. generate_appcast reads its own
    # output file as a base and MERGES new items into it, so aiming -o at the published feed would
    # accumulate every past release's item after the first release (docs/appcast.xml pre-exists on
    # every run). Regenerating into a fresh target gives a genuine single-item feed — the whole
    # appcast rebuilt each release. History lives in GitHub Releases, not the feed; a single item
    # also sidesteps the one-download-prefix concern when each release's URL is per-tag. The private
    # EdDSA key is read from the Keychain by generate_appcast itself.
    step "Generating docs/appcast.xml"
    rm -rf "$STAGING_DIR"
    mkdir -p "$STAGING_DIR"
    cp "$DMG_OUT" "$STAGING_DIR/Crema-$VERSION.dmg"
    # Release notes, or the update panel opens blank — asking the user to authorize
    # an update the app refuses to describe. generate_appcast embeds a
    # <basename>.html sitting next to the archive as that item's <description>, so
    # the notes are staged beside the dmg under the matching name.
    #
    # Source, in order: an explicit file (CREMA_RELEASE_NOTES), else
    # release-notes/<version>.html, else the same name with .md, otherwise the
    # commit subjects since the previous tag. The directory sits at the repository
    # root, versioned — the text ships in the appcast and in the GitHub release
    # anyway, so keeping it local only meant a shipped note nobody could recover —
    # and deliberately NOT under docs/, which is the published Pages root: a notes
    # file dropped there ships as a public page nobody linked. The fallback is not
    # a placeholder: this repo writes subjects as sentences, so it reads as prose
    # rather than as a changelog dump — and it can never be forgotten, which is the
    # property a hand-written file lacks.
    #
    # .html is looked up FIRST because it is the only source that survives prose.
    # An .html file is copied verbatim; anything else is rendered one bullet per
    # line, which is a fine changelog and a terrible essay — and this repo kept
    # writing essays. 1.5.0 shipped its panel reading "*Crema 1.5.0**" with the
    # asterisks intact, because a hand-written Markdown .md was fed to the
    # bullet-per-line path and escaped on the way. Preferring .html removes the
    # need to remember an environment variable; the guard below removes the need
    # to remember anything at all.
    NOTES_HTML="$STAGING_DIR/Crema-$VERSION.html"
    if [[ -n "${CREMA_RELEASE_NOTES:-}" ]]; then
        NOTES_SRC="$CREMA_RELEASE_NOTES"
    elif [[ -f "$REPO_ROOT/release-notes/$VERSION.html" ]]; then
        NOTES_SRC="$REPO_ROOT/release-notes/$VERSION.html"
    else
        NOTES_SRC="$REPO_ROOT/release-notes/$VERSION.md"
    fi
    escape_html() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }
    if [[ -f "$NOTES_SRC" && "$NOTES_SRC" == *.html ]]; then
        cp "$NOTES_SRC" "$NOTES_HTML"
        info "Release notes: $NOTES_SRC (verbatim HTML)"
    else
        NOTES_LINES=''
        if [[ -f "$NOTES_SRC" ]]; then
            # Markdown prose in a bullet-per-line source is the 1.5.0 defect, and it
            # is invisible until a user opens the update panel: the build is green,
            # the feed validates, the signature verifies, and the text is mangled.
            # `**` and a leading `#` are the two marks that cannot be anything else;
            # italics are left alone deliberately, since `some_symbol_name` would
            # make that check accuse clean files.
            if grep -qE '\*\*|^[[:space:]]*#{1,6}[[:space:]]' "$NOTES_SRC"; then
                fail "$NOTES_SRC looks like Markdown prose, and this path renders one bullet per line — the panel would show the asterisks and hashes literally (1.5.0 shipped exactly that). Write the notes as HTML at ${NOTES_SRC%.md}.html, which is copied verbatim and is now the first thing looked up."
            fi
            NOTES_LINES="$(grep -v '^[[:space:]]*$' "$NOTES_SRC" | sed 's/^[[:space:]]*[-*][[:space:]]*//')"
            info "Release notes: $NOTES_SRC"
        else
            PREV_TAG="$(git -C "$REPO_ROOT" describe --tags --abbrev=0 2>/dev/null || true)"
            if [[ -n "$PREV_TAG" ]]; then
                NOTES_LINES="$(git -C "$REPO_ROOT" log --no-merges --format='%s' "$PREV_TAG..HEAD" 2>/dev/null || true)"
                info "Release notes: commit subjects since $PREV_TAG (no $NOTES_SRC)"
            fi
        fi
        [[ -n "$NOTES_LINES" ]] || fail "No release notes and none derivable (no $NOTES_SRC, and no commits since the last tag). Sparkle would show a blank panel; write ${NOTES_SRC%.md}.html (copied verbatim, and the first path looked up) or set CREMA_RELEASE_NOTES."
        {
            printf '<h2>Crema %s</h2>\n<ul>\n' "$VERSION"
            printf '%s\n' "$NOTES_LINES" | escape_html | sed 's|.*|<li>&</li>|'
            printf '</ul>\n'
        } >"$NOTES_HTML"
    fi

    STAGED_APPCAST="$STAGING_DIR/appcast.xml"   # fresh each run; the committed feed is never the merge base
    "$GENERATE_APPCAST" \
        --download-url-prefix "https://github.com/colatte/crema/releases/download/$TAG/" \
        -o "$STAGED_APPCAST" \
        "$STAGING_DIR" \
        || fail "generate_appcast failed. Is your Sparkle EdDSA private key in the Keychain?"
    [[ -f "$STAGED_APPCAST" ]] || fail "generate_appcast finished but $STAGED_APPCAST is missing."

    # A missing enclosure signature is a dead feed: SUPublicEDKey is set, so every client rejects an
    # unsigned update at runtime. generate_appcast omits the signature — printing only a "SUPublicEDKey
    # … does not match" warning while still exiting 0 — when the signing key's public half differs from
    # the one baked into the app. Fail before publishing so that mismatch can't ship as a green build.
    # `|| true` because a no-match must reach the fail below (pipefail makes the
    # empty case an error), not abort the run without ever naming the cause.
    ENCLOSURE_SIG="$(grep -o 'sparkle:edSignature="[^"]*"' "$STAGED_APPCAST" | head -1 | sed 's/^[^"]*"//; s/"$//')" || true
    [[ -n "$ENCLOSURE_SIG" ]] || fail "generate_appcast produced a feed with no sparkle:edSignature — the Sparkle signing key does not match the app's SUPublicEDKey (see the warning above). The feed would be rejected at runtime; fix the signing key (generate_keys) and re-run."

    # The app ships SURequireSignedFeed, so a feed without a signature block is a feed
    # every updated client rejects — and Sparkle only falls back to unsigned operation
    # after 20 days of failures (SUSignedFeedFailureExpirationInterval). generate_appcast
    # signs the feed on its own when the staged app carries the key; this catches the day
    # it stops (key dropped from Info.plist, or a signing key that no longer matches).
    # The cp to $APPCAST below is byte-for-byte, so a signature that passes here survives.
    grep -q '<!-- sparkle-signatures:' "$STAGED_APPCAST" \
        || fail "generate_appcast produced an UNSIGNED feed, but the app ships SURequireSignedFeed — every client carrying that key would reject this appcast. Check that Crema/Info.plist still has SURequireSignedFeed and that the Sparkle EdDSA private key is in the Keychain."

    # The notes were staged, but only the feed proves they were picked up: the file
    # has to be named for the archive or generate_appcast ignores it in silence, and
    # a feed with no description is the blank panel this staging exists to prevent.
    grep -qE '<description>|releaseNotesLink' "$STAGED_APPCAST" \
        || fail "The feed carries no <description> — generate_appcast did not pick up $NOTES_HTML (the .html must share the archive's basename). Sparkle would show a blank update panel."

    # The CFBundleVersion stamp is the linchpin that makes any update fire: generate_appcast reads
    # sparkle:version straight from the built app's CFBundleVersion, and Sparkle compares that. If the
    # stamp silently fails to flow (a fixed CFBundleVersion in Info.plist, GENERATE_INFOPLIST_FILE
    # changing), the feed would carry sparkle:version="1" while this run believes it shipped
    # $BUILD_NUMBER — a dead feed no client ever updates from. The archive-time check (built app reports
    # build N) is only advisory; hard-fail here, on the published feed, where the value actually matters.
    # Sparkle 2.x emits sparkle:version as a child element (<sparkle:version>10101</sparkle:version>),
    # older layouts as an enclosure attribute (sparkle:version="10101"); match either and take the
    # numeric build. (sparkle:shortVersion, sparkle:shortVersionString hold the marketing string, not
    # this number.) CFBundleVersion is purely numeric, so the digit extraction is unambiguous.
    # Split like the two above: a feed with no version at all is exactly what the
    # fail below exists to report, and pipefail would otherwise end the run there
    # in silence.
    FEED_VERSION="$(grep -oE '<sparkle:version>[^<]*</sparkle:version>|sparkle:version="[^"]*"' "$STAGED_APPCAST" | head -1 | grep -oE '[0-9]+' | head -1)" || true
    [[ "$FEED_VERSION" == "$BUILD_NUMBER" ]] \
        || fail "generate_appcast wrote sparkle:version=\"$FEED_VERSION\", but this build is $BUILD_NUMBER — the CFBundleVersion stamp did not reach the feed. A feed carrying the wrong (or stale 1) version means no client sees the update; fix the stamp and re-run."
    # The marketing string is what the update panel names; the feed must carry the tag's.
    FEED_SHORT_VERSION="$(grep -oE '<sparkle:shortVersionString>[^<]*</sparkle:shortVersionString>|sparkle:shortVersionString="[^"]*"' "$STAGED_APPCAST" | head -1 | sed -E 's/<[^>]*>//g; s/^[^"]*"//; s/"$//')" || true
    [[ "$FEED_SHORT_VERSION" == "$VERSION" ]] \
        || fail "generate_appcast wrote sparkle:shortVersionString=\"$FEED_SHORT_VERSION\", but this release is $VERSION — MARKETING_VERSION did not reach the feed."

    cp "$STAGED_APPCAST" "$APPCAST"
    [[ -f "$APPCAST" ]] || fail "generate_appcast finished but $APPCAST is missing."
    info "Wrote docs/appcast.xml — enclosure Crema-$VERSION.dmg, sparkle:version $FEED_VERSION (read back from the feed)."

    # Optional sanity check: verify the enclosure against the signature the appcast just embedded.
    # This proves the signature is internally consistent with the local signing key; it does NOT
    # prove that key's public half matches the SUPublicEDKey baked into the app — the definitive
    # match is the runtime EdDSA check exercised by the E2E in docs/RELEASE-GUIDE.md.
    # Optional has to mean optional: without the split, a missing sign_update is a
    # hard abort right here — the strictest possible reading of a check the comment
    # above calls a sanity check, and the summary at the end never prints.
    SIGN_UPDATE="$(find_sparkle_tool sign_update)" || true
    if [[ -n "$SIGN_UPDATE" ]]; then
        if "$SIGN_UPDATE" --verify "$DMG_VERSIONED" "$ENCLOSURE_SIG" >/dev/null 2>&1; then
            info "EdDSA enclosure signature verifies against the local signing key."
        else
            info "${RED}Warning:${RESET} the enclosure EdDSA signature did not verify — check your Sparkle signing key before publishing."
        fi
    fi
fi

# 6. Cleanup + summary

step "Cleaning intermediates"
rm -rf "$BUILD_DIR" "$STAGING_DIR"

DMG_SIZE="$(du -h "$DMG_OUT" | cut -f1 | tr -d ' ')"
DMG_SHA256="$(shasum -a 256 "$DMG_OUT" | cut -d' ' -f1)"
printf '\n%s✓ %s ready%s\n' "$GREEN$BOLD" "$DMG_NAME" "$RESET"
info "File:    $DMG_OUT ($DMG_SIZE)"
info "SHA-256: $DMG_SHA256"
info "Version: $VERSION (build $BUILD_NUMBER)   ·   Tag to publish: $TAG"

if [[ -n "$SIGN_IDENTITY" ]]; then
    info "Enclosure: $DMG_VERSIONED   ·   Appcast: docs/appcast.xml (regenerated, uncommitted)"
    printf '\n%sNext%s — test it, then publish (see docs/RELEASE-GUIDE.md):\n' "$BOLD" "$RESET"
    info "1. open \"$DMG_OUT\"   → drag Crema into Applications, confirm it launches."
    info "2. Create the release with BOTH dmgs (same bytes, two names):"
    info "   gh release create $TAG \"$DMG_OUT\" \"$DMG_VERSIONED\" --target main --title \"Crema $VERSION\" --notes \"…\" --latest"
    info "     · Crema.dmg          → the README's releases/latest/download/Crema.dmg link"
    info "     · Crema-$VERSION.dmg → the appcast enclosure (its URL in docs/appcast.xml)"
    info "   and put these three lines in the Release body, for whoever checks a first download by hand:"
    info "     SHA-256 of Crema.dmg: $DMG_SHA256"
    info "     SHA-256 of the signing certificate: ${CERT_SHA256:-}"
    info "     How to check both: https://github.com/colatte/crema#verifying-the-download"
    info "3. Publish the appcast (Pages serves /docs from main, and main takes no direct push — docs/GITHUB.md) — this script did NOT commit:"
    info "   git checkout -b release/$VERSION && git add docs/appcast.xml && git commit -m \"chore(release): appcast $VERSION\""
    info "   git push -u origin release/$VERSION && gh pr create --base main --title \"chore(release): appcast $VERSION\" --body \"…\" && gh pr checks --watch && gh pr merge --merge"
    info "4. Confirm it is live and points at this release:"
    info "   curl -fsS https://colatte.github.io/crema/appcast.xml | grep -E 'sparkle:version|Crema-$VERSION\\.dmg'"
else
    printf '\n%sNote%s — ad-hoc test build: no appcast, no enclosure (leave CREMA_SIGN_IDENTITY unset for a real release).\n' "$BOLD" "$RESET"
    info "open \"$DMG_OUT\"   → drag Crema into Applications, confirm it launches."
fi
