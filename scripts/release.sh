#!/bin/zsh
# HITList release: bump the build number (and optionally the version), regenerate, run the preflight
# tests, archive + export iOS and macOS, verify entitlements, upload to App Store Connect, commit and tag.
#
# Usage:
#   scripts/release.sh                 # full run, both platforms; preflight = core + macOS + iOS tests
#   scripts/release.sh --version 0.2.0 # also set MARKETING_VERSION; needs a "## 0.2.0" section in CHANGELOG.md
#   scripts/release.sh ios|macos       # one platform
#   scripts/release.sh --quick         # preflight runs core + macOS tests only (skips the iOS suite)
#   scripts/release.sh --no-upload     # build and verify only
#   scripts/release.sh --no-bump       # keep the current build number
#   scripts/release.sh --skip-tests    # no preflight at all (emergencies only)
#   scripts/release.sh --skip-schema-check
#
# Tags: every upload is tagged build-N; a run with --version also tags vX.Y.Z. CHANGELOG.md's section for
# the version gets the build number and date appended to its heading.
#
# Without --version the run releases a new build of the current version (since 2026-11-10 the version stays
# 0.9.0, so the testers' builds never wait for Beta App Review). That build needs its own section,
# "## 0.9.0 (21)", in CHANGELOG.md before the run, and the run stamps it with the date. The preflight's
# SettingsTests also fails while WhatsNew.swift has no entry for the new build.
#
# Environment overrides: ASC_KEY_ID, ASC_ISSUER_ID (App Store Connect API key, .p8 must live in
# ~/.appstoreconnect/private_keys/). Defaults are George's "hitlist-upload" key.
#
# Schema drift check: if a CloudKit management token is saved (`xcrun cktool save-token`), the script
# exports the Development and Production schemas and refuses to upload while they differ, because
# a build whose models need undeployed schema changes would fail to sync in Production. Without a
# token it prints a warning and continues. The Production export is also handed to the preflight
# (`CloudKitSchemaTests`, through TEST_RUNNER_HITLIST_CLOUDKIT_SCHEMA), which fails when Production lacks a
# field the models have: the diff alone is blind to a field missing from both environments, which is how
# three TaskItem fields went undeployed for a week and stopped a tester's sync (2026-11-06).
# In the task store's container only the record types this release syncs through are compared (the mirror's:
# CD_*, CDMR, Users); anything else in its Development is listed and left out (round 28's test runs of HITList's own
# sync engine once left HL* types there; George reset that side on 2026-11-16).
#
# The preflight's tests run side by side (scripts/test.sh, round 44) and at full depth when sync, Claude's tools, the import or dates changed
# since the last build's tag (scripts/changed-tests.sh); the two archives are built side by side too, each in an empty folder of its own. Exports, checks and uploads come
# one after the other, and nothing is exported before both archives are there. A run that stops before the upload, by a check that fails, a
# command that fails or Ctrl-C, says where, and takes the build number back, so the next one can start. How long each step took is said after
# it, and all of them at the end.
# `scripts/test.sh scripts` runs this script against a pretend Xcode: every way it stops, and that it uploads nothing then.
#
# The sync engine (dev/SYNC-ENGINE.md) has a container of its own (SYNC_CONTAINER_ID) and its schema is a file in the
# repository: dev/cloudkit/sync-engine.ckdb, pinned to the engine's own table by SyncEngineSchemaFileTests. From the
# release in which SYNC_ENGINE_LIVE is 1 (0.9.14: a released build may run the engine for a store that was moved to
# it) this script refuses to upload while that container's Production lacks a record type or a field the file has.
# Its Development side is not compared with Production: the engine's own test runs write a field of their own there
# on purpose. That is also why its schema is never deployed from whatever Development happens to hold: the three
# steps the failure prints (reset Development, import the file, deploy) put exactly the file into Production.
set -euo pipefail
unsetopt BG_NICE # what runs in the background here is what is waited for

# 1 from the release whose builds may run HITList's own sync engine; 0 while it ships switched off.
SYNC_ENGINE_LIVE=1
SYNC_SCHEMA_FILE=dev/cloudkit/sync-engine.ckdb

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

TEAM_ID=UC8N98H3RT
CONTAINER_ID=iCloud.com.trammells.hitlist
SHARED_CONTAINER_ID=iCloud.com.trammells.hitlist.shared
SYNC_CONTAINER_ID=iCloud.com.trammells.hitlist.sync
# The App Store Connect key's ids are not in the public repository (brief 166): from the environment, or from the
# untracked Config/Local.xcconfig ("ASC_KEY_ID = …", "ASC_ISSUER_ID = …"), checked below with the feedback address.
local_setting() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*([^[:space:]]+).*/\\1/p" Config/Local.xcconfig 2>/dev/null | tail -1 || true; }
KEY_ID="${ASC_KEY_ID:-$(local_setting ASC_KEY_ID)}"
ISSUER_ID="${ASC_ISSUER_ID:-$(local_setting ASC_ISSUER_ID)}"

PLATFORMS=(ios macos)
UPLOAD=1; BUMP=1; TESTS=1; QUICK=0; SCHEMA_CHECK=1; NEW_VERSION=""; SECOND_TRY=0
expect_version=0
for arg in "$@"; do
  if (( expect_version )); then NEW_VERSION="$arg"; expect_version=0; continue; fi
  case "$arg" in
    ios) PLATFORMS=(ios) ;;
    macos) PLATFORMS=(macos) ;;
    --version) expect_version=1 ;;
    --version=*) NEW_VERSION="${arg#--version=}" ;;
    --quick) QUICK=1 ;;
    --no-upload) UPLOAD=0 ;;
    --no-bump) BUMP=0 ;;
    --skip-tests) TESTS=0 ;;
    --skip-schema-check) SCHEMA_CHECK=0 ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "unknown argument: $arg"; exit 2 ;;
  esac
done
(( expect_version )) && { echo "--version needs a value, e.g. --version 0.2.0"; exit 2; }
if [[ -n "$NEW_VERSION" ]]; then
  [[ "$NEW_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like 0.2.0, got: $NEW_VERSION"; exit 2; }
  grep -qE "^## $NEW_VERSION( |\$)" CHANGELOG.md || { echo "CHANGELOG.md has no '## $NEW_VERSION' section; write what changed first"; exit 2; }
fi

# Each step of a second or more says how long it took when the next one begins, and the end lists them all.
STEP=""; STEP_BEGAN=0; TIMES=()
took() { local s=$1; if (( s < 60 )); then print "$s s"; else print "$(( s / 60 )) min $(( s % 60 )) s"; fi; }
step_ends() {
  if [[ -n "$STEP" ]] && (( SECONDS > STEP_BEGAN )); then
    TIMES+=("$(took $(( SECONDS - STEP_BEGAN ))): $STEP")
    print "($(took $(( SECONDS - STEP_BEGAN ))))"
  fi
  STEP=""
}
step() { step_ends; STEP="$1"; STEP_BEGAN=$SECONDS; print -P "\n%F{cyan}== $1%f"; }
tell_times() { step_ends; print "\nHow long it took:"; print -l -- "  "${^TIMES} "  $(took $SECONDS) in all"; }

# However a run stops, it says so, and until something may have been uploaded it takes back what it changed. The folder had no changes when
# it began (checked below), so the files a bump changes, project.yml and what xcodegen makes of it, are taken from the last commit.
CHANGED=0; UPLOADING=0; SAID=0
BUMPED=(project.yml HITList.xcodeproj HITList/Info.plist)
revert_bump() {
  trap '' INT TERM HUP; set +e # neither a second Ctrl-C nor something that fails may stop this halfway
  if (( CHANGED )); then
    CHANGED=0
    if git checkout -q -- $BUMPED && git diff --quiet HEAD -- $BUMPED; then print "Nothing was uploaded; the build number is as it was."
    else print -P "%F{red}Nothing was uploaded, but the build number could not be taken back. Before the next run: git checkout -- $BUMPED%f"; fi
  elif (( UPLOADING )); then
    print "Build $NEXT may be with Apple already, so its number is not taken back and the folder stays as it is: tell Claude before the next run."
  fi
}
fail() { SAID=1; print -P "%F{red}✗ $1%f"; step_ends; revert_bump; exit 1; }
# Two archives in the background do not hear Ctrl-C: they are told (stop_all).
source scripts/test-parts.sh
interrupted() { trap '' INT TERM HUP; set +e; SAID=1; print -P "\n%F{red}✗ interrupted%f"; stop_all; revert_bump; exit 130; }
trap interrupted INT TERM HUP
# A command that fails with no `fail` of its own ends the script on the spot (`set -e`): a full disk, a tool that is gone. Both traps: zsh
# 5.9 leaves EXIT out when that happens in a function, and ZERR knows the line. Not in the background, where one archive's failure would take
# the number back under the other.
stopped() { # <exit code> [<the line in a function's caller> <the line>]
  (( $1 == 0 || SAID || ZSH_SUBSHELL )) && return 0
  SAID=1; local line="${2:-${3:-}}"
  print -P "\n%F{red}✗ stopped${STEP:+ in \"$STEP\"}: a command failed with $1${line:+ (scripts/release.sh, line $line)}%f"
  step_ends; revert_bump; exit $1
}
trap 'stopped $? "${${funcfiletrace[-1]-}##*:}" $LINENO' ZERR
trap 'stopped $?' EXIT

DIRTY=$(git status --porcelain)
if [[ -n "$DIRTY" ]]; then
  fail "working tree is dirty; commit or stash first so the release tag matches what was built"
fi

# ---- the feedback address (brief 166: a build setting, never in the public source) -------------------
FEEDBACK_ADDRESS=$(local_setting HIT_FEEDBACK_ADDRESS)
[[ "$FEEDBACK_ADDRESS" == ?*@?* ]] || fail "no feedback address: create Config/Local.xcconfig with the line 'HIT_FEEDBACK_ADDRESS = <address>' (untracked; see Config/HITList.xcconfig)"
[[ -n "$KEY_ID" && -n "$ISSUER_ID" ]] || fail "no App Store Connect key ids: add 'ASC_KEY_ID = …' and 'ASC_ISSUER_ID = …' to Config/Local.xcconfig, or set them in the environment"

# ---- notes for a build-only release (before anything slow or changed) -----------------------------
# "## 0.9.0 (21)": the section for the build this run is about to make. Empty for a --version run (its
# "## X.Y.Z" section was checked above) and for --no-bump (a rebuild of a build that has its notes).
BUILD_HEADING=""
if [[ -z "$NEW_VERSION" ]] && (( BUMP )); then
  NOTES_VERSION=$(grep -E '^[[:space:]]+MARKETING_VERSION:' project.yml | awk '{print $2}' | tr -d '"')
  NOTES_BUILD=$(grep -E '^[[:space:]]+CURRENT_PROJECT_VERSION:' project.yml | awk '{print $2}')
  [[ "$NOTES_BUILD" =~ ^[0-9]+$ ]] || fail "could not read CURRENT_PROJECT_VERSION from project.yml"
  BUILD_HEADING="## $NOTES_VERSION ($((NOTES_BUILD + 1)))"
  grep -qxF "$BUILD_HEADING" CHANGELOG.md || fail "CHANGELOG.md has no '$BUILD_HEADING' section (unstamped, on a line of its own); write what changed in this build first, and its entry in WhatsNew.swift"
fi

# ---- schema drift (first: nothing is bumped or built until the schemas match) ---------------------
# The models' fields reach CloudKit Development as soon as a Development build saves a record with them;
# Production only gets them when George deploys in the CloudKit dashboard. A build whose models need
# undeployed fields would fail to sync in Production, so this refuses to go on while the two differ.
# `schema_only <file.ckdb> <regex>`: the schema with only the record types whose name matches; `schema_others`: the
# names of the rest.
schema_only() {
  awk -v keep="$2" '
    /^[[:space:]]*RECORD TYPE / { inblock = 1; show = ($3 ~ keep) }
    { if (!inblock || show) print }
    inblock && /^[[:space:]]*\);/ { inblock = 0 }
  ' "$1"
}
schema_others() { awk -v keep="$2" '/^[[:space:]]*RECORD TYPE / { if ($3 !~ keep) print $3 }' "$1" | tr '\n' ' '; }

if (( SCHEMA_CHECK && UPLOAD )); then
  step "CloudKit schema drift check"
  TMP=$(mktemp -d)
  # Every container this release syncs with: the task store's, Shared Tasks' own (brief 51, 0.7.0), and the sync
  # engine's own once it is live.
  CONTAINERS=("$CONTAINER_ID" "$SHARED_CONTAINER_ID")
  for CID in "${CONTAINERS[@]}"; do
    if xcrun cktool export-schema --team-id "$TEAM_ID" --container-id "$CID" \
         --environment development --output-file "$TMP/$CID-dev.ckdb" >/dev/null 2>&1 &&
       xcrun cktool export-schema --team-id "$TEAM_ID" --container-id "$CID" \
         --environment production --output-file "$TMP/$CID-prod.ckdb" >/dev/null 2>&1; then
      # What this release syncs through: everything in Shared Tasks' container and in the engine's; in the task
      # store's, the mirror's record types.
      KEEP='.'
      [[ "$CID" == "$CONTAINER_ID" ]] && KEEP='^(CD_|CDMR$|Users$)'
      schema_only "$TMP/$CID-dev.ckdb" "$KEEP" > "$TMP/$CID-dev-used.ckdb"
      schema_only "$TMP/$CID-prod.ckdb" "$KEEP" > "$TMP/$CID-prod-used.ckdb"
      OTHERS=$(schema_others "$TMP/$CID-dev.ckdb" "$KEEP")
      if [[ -n "${OTHERS// /}" ]]; then
        print -P "%F{yellow}$CID: Development also holds record types this release does not sync through, left out of the comparison: $OTHERS%f"
        print -P "%F{yellow}Do not press Deploy Schema Changes for this container while they are there: it deploys everything. Reset Development first (CloudKit Console → $CID → Development → Reset Environment…, or: xcrun cktool reset-schema --team-id $TEAM_ID --container-id $CID).%f"
      fi
      if ! diff -qB "$TMP/$CID-dev-used.ckdb" "$TMP/$CID-prod-used.ckdb" >/dev/null; then
        diff -B "$TMP/$CID-dev-used.ckdb" "$TMP/$CID-prod-used.ckdb" || true
        print -P "%F{yellow}Deploy first: icloud.developer.apple.com → CloudKit Database → $CID → Development → Deploy Schema Changes… → Production. Then run this again (nothing was changed here).%f"
        fail "$CID: Development schema differs from Production (see the lines above: '<' is Development, '>' Production). Or pass --skip-schema-check."
      fi
      echo "$CID: Development and Production schemas match (for the record types this release syncs through)."
      if [[ "$CID" == "$CONTAINER_ID" ]]; then
        # xcodebuild forwards TEST_RUNNER_* to the test process: the preflight's CloudKitSchemaTests reads the
        # export and fails if a field the models have is missing from Production (see the header).
        export TEST_RUNNER_HITLIST_CLOUDKIT_SCHEMA="$TMP/$CID-prod.ckdb"
      fi
    else
      print -P "%F{yellow}$CID: could not export its schemas (no cktool management token saved?); skipping its drift check. Run: xcrun cktool save-token --type management%f"
    fi
  done

  # The sync engine's container: Production must hold every record type and field of the schema file.
  if (( SYNC_ENGINE_LIVE )); then
    CID="$SYNC_CONTAINER_ID"
    # `schema_fields <file.ckdb>`: one line per field, "RecordType field TYPE", without CloudKit's own fields, its
    # own Users type and the index words (QUERYABLE, SEARCHABLE, SORTABLE), which may differ.
    schema_fields() {
      awk '
        /^[[:space:]]*RECORD TYPE / { type = $3; next }
        /^[[:space:]]*\);/ { type = ""; next }
        type == "" || type == "Users" || $1 == "GRANT" || $1 ~ /^"___/ { next }
        { kind = $2; sub(/,$/, "", kind); print type, $1, kind }
      ' "$1" | sort
    }
    [[ -f "$SYNC_SCHEMA_FILE" ]] || fail "$SYNC_SCHEMA_FILE is missing"
    if xcrun cktool export-schema --team-id "$TEAM_ID" --container-id "$CID" \
         --environment production --output-file "$TMP/$CID-prod.ckdb" >/dev/null 2>&1; then
      schema_fields "$SYNC_SCHEMA_FILE" > "$TMP/$CID-file.fields"
      schema_fields "$TMP/$CID-prod.ckdb" > "$TMP/$CID-prod.fields"
      MISSING=$(comm -23 "$TMP/$CID-file.fields" "$TMP/$CID-prod.fields")
      if [[ -n "$MISSING" ]]; then
        echo "$MISSING" | sed 's/^/  missing in Production: /'
        # Development already holds exactly the file (the supervisor imported it): one click is left.
        if xcrun cktool export-schema --team-id "$TEAM_ID" --container-id "$CID" \
             --environment development --output-file "$TMP/$CID-dev.ckdb" >/dev/null 2>&1 \
           && schema_fields "$TMP/$CID-dev.ckdb" > "$TMP/$CID-dev.fields" \
           && cmp -s "$TMP/$CID-file.fields" "$TMP/$CID-dev.fields"; then
          print -P "%F{yellow}One step (its test side already holds exactly $SYNC_SCHEMA_FILE):%f"
          print -P "%F{yellow}  icloud.developer.apple.com → CloudKit Database → $CID → Development → Deploy Schema Changes… → Deploy%f"
        else
          print -P "%F{yellow}Three steps, in this order (the first two touch only the sync engine's test side, never anyone's tasks):%f"
          print -P "%F{yellow}  1. xcrun cktool reset-schema --team-id $TEAM_ID --container-id $CID%f"
          print -P "%F{yellow}  2. xcrun cktool import-schema --team-id $TEAM_ID --container-id $CID --environment development --file $SYNC_SCHEMA_FILE%f"
          print -P "%F{yellow}  3. icloud.developer.apple.com → CloudKit Database → $CID → Development → Deploy Schema Changes… → Production%f"
        fi
        fail "$CID: Production lacks what the sync engine sends (above). Then run this again (nothing was changed here). Or pass --skip-schema-check."
      fi
      echo "$CID: Production holds every record type and field of $SYNC_SCHEMA_FILE."
    else
      print -P "%F{yellow}$CID: could not export its Production schema (no cktool management token saved?); skipping its check. Run: xcrun cktool save-token --type management%f"
    fi
  fi
fi

# ---- signing (before anything slow or changed) ------------------------------------------------------
# The export for the App Store needs George's developer account in Xcode, and it comes last: that the account was gone would
# have shown after half an hour of tests and builds (2026-12-27: a build that started as the Mac woke, its keychain still
# locked, made Xcode drop the account). So the last run's iPhone archive is exported once more first, to nowhere: half a minute.
LAST_ARCHIVE="$ROOT/build.noindex/archives/HITList-ios.xcarchive"
if [[ -d "$LAST_ARCHIVE" ]]; then
  step "Signing check"
  SIGNING=$(mktemp -d)
  if ! xcodebuild -exportArchive -archivePath "$LAST_ARCHIVE" -exportOptionsPlist ExportOptions.plist \
       -exportPath "$SIGNING/out" -allowProvisioningUpdates > "$SIGNING/export.log" 2>&1; then
    grep -E "^error:|^  [A-Z]" "$SIGNING/export.log" | sort -u | head -8 || true
    if grep -q "No Accounts" "$SIGNING/export.log"; then
      print -P "%F{yellow}Xcode has no developer account. Open Xcode → Settings… → Accounts, add your Apple Account (+), sign in, and run this again.%f"
    fi
    fail "Xcode can't sign for the App Store (nothing was changed here; log: $SIGNING/export.log)"
  fi
  rm -rf "$SIGNING"
  echo "Xcode signs for the App Store (tried on the last archive)."
fi

# ---- build number -------------------------------------------------------------------------------
CURRENT=$(grep -E '^[[:space:]]+CURRENT_PROJECT_VERSION:' project.yml | awk '{print $2}')
MARKETING=$(grep -E '^[[:space:]]+MARKETING_VERSION:' project.yml | awk '{print $2}' | tr -d '"')
[[ "$CURRENT" =~ ^[0-9]+$ ]] || fail "could not read CURRENT_PROJECT_VERSION from project.yml"
LOGDIR="$ROOT/build.noindex/logs"; mkdir -p "$LOGDIR"
if [[ -n "$NEW_VERSION" && "$NEW_VERSION" != "$MARKETING" ]]; then
  step "Version $MARKETING -> $NEW_VERSION"
  CHANGED=1
  sed -i '' -E "s/^([[:space:]]+MARKETING_VERSION:) .*/\1 \"$NEW_VERSION\"/" project.yml
  sed -i '' -E "s/^([[:space:]]+CFBundleShortVersionString:) .*/\1 \"$NEW_VERSION\"/" project.yml
  grep -qE "^[[:space:]]+MARKETING_VERSION: \"$NEW_VERSION\"\$" project.yml || fail "MARKETING_VERSION change did not apply"
  grep -qE "^[[:space:]]+CFBundleShortVersionString: \"$NEW_VERSION\"\$" project.yml || fail "CFBundleShortVersionString change did not apply"
  MARKETING="$NEW_VERSION"
fi
if (( BUMP )); then
  NEXT=$((CURRENT + 1))
  step "Bump build $CURRENT -> $NEXT (version $MARKETING)"
  CHANGED=1
  # BSD sed has no \s; use a POSIX class, then prove the bump landed (a silent no-op would re-upload the old build).
  sed -i '' -E "s/^([[:space:]]+CURRENT_PROJECT_VERSION:) .*/\1 $NEXT/" project.yml
  sed -i '' -E "s/^([[:space:]]+CFBundleVersion:) .*/\1 \"$NEXT\"/" project.yml
  grep -qE "^[[:space:]]+CURRENT_PROJECT_VERSION: $NEXT\$" project.yml || fail "CURRENT_PROJECT_VERSION bump did not apply"
  grep -qE "^[[:space:]]+CFBundleVersion: \"$NEXT\"\$" project.yml || fail "CFBundleVersion bump did not apply"
else
  NEXT=$CURRENT
  step "Keeping build $NEXT (version $MARKETING)"
fi

step "Generate Xcode project"
xcodegen generate >/dev/null

# ---- preflight ----------------------------------------------------------------------------------
# Nothing is archived until every suite passes: HITListCore, the app tests on the Mac and (unless --quick)
# on the iPhone simulator. The upload that follows cannot be taken back, so the bump is reverted on failure. A test that
# fails once and then passes alone (scripts/test.sh, "A second try") does not stop it; the last line of the run says so.
# Full depth when what the last build did not have touches sync, Claude's tools, the import or dates, or when that can't be told.
if (( TESTS )); then
  SUITES=(core macos ios); if (( QUICK )); then SUITES=(core macos); fi
  DEPTH=$(scripts/changed-tests.sh --depth "build-$CURRENT") || DEPTH=whole
  step "Preflight tests: ${SUITES[*]} ($DEPTH depth)"
  if [[ "$DEPTH" != everyday ]]; then SUITES=(--whole $SUITES); fi
  STARTED=$(mktemp)
  if ! scripts/test.sh "${SUITES[@]}"; then
    fail "preflight tests failed; nothing was built or uploaded (build number reverted)"
  fi
  if [[ "$LOGDIR/second-tries.log" -nt "$STARTED" ]]; then SECOND_TRY=1; fi
  rm -f "$STARTED"
else
  print -P "%F{yellow}Preflight tests skipped (--skip-tests).%f"
fi

# ---- archive / export / verify ------------------------------------------------------------------
# .noindex: Spotlight must not offer these app copies when George types "HITList".
# Each release builds from an empty folder of its own, never on top of the last one's: an incremental build after a Swift edit
# leaves Siri's phrase data out of the iPhone app (round 39), and the check below then stopped a run whose tests had taken
# half an hour. Until 1.0.1 whoever prepared a release emptied Xcode's folder by hand.
# Both at once, each in a folder of its own (367 s together on a busy Mac against 612 + 435 one after the other, round 44).
ARCHIVES="$ROOT/build.noindex/archives"
ARCHIVE_BUILD="$ROOT/build.noindex/archive-build"
mkdir -p "$ARCHIVES"
rm -rf "$ARCHIVE_BUILD"
archive() { # <ios|macos>: its exit code is xcodebuild's
  local dest='generic/platform=iOS'; if [[ $1 == macos ]]; then dest='generic/platform=macOS'; fi
  rm -rf "$ARCHIVE_BUILD/$1" "$ARCHIVES/HITList-$1.xcarchive"; mkdir -p "$ARCHIVE_BUILD/$1"
  xcodebuild archive -project HITList.xcodeproj -scheme HITList -destination "$dest" -derivedDataPath "$ARCHIVE_BUILD/$1" \
    -archivePath "$ARCHIVES/HITList-$1.xcarchive" -allowProvisioningUpdates > "$LOGDIR/archive-$1.log" 2>&1
}
archive_errors() {
  grep -E "error:|failed with exit code|The following build commands failed" -A2 "$LOGDIR/archive-$1.log" | head -30 || true
  tail -12 "$LOGDIR/archive-$1.log" || true
}
rm -rf "$ROOT/build.noindex/ios" "$ROOT/build.noindex/mac"
step "Archive ${(j: and :)PLATFORMS}"
typeset -A JOB CODE
for p in $PLATFORMS; do archive $p & job=$!; JOB[$p]=$job; done # (zsh takes `JOB[$p]=$!` for the two characters)
# `fail` in a job in the background would not stop this script: both codes are read here, and both jobs have ended before either counts.
for p in $PLATFORMS; do CODE[$p]=0; wait $JOB[$p] || CODE[$p]=$?; done
FAILED=()
for p in $PLATFORMS; do
  if (( CODE[$p] == 0 )) && [[ -d "$ARCHIVES/HITList-$p.xcarchive" ]]; then echo "$p: archived"; continue; fi
  archive_errors $p
  # Stopped from outside, or in the other's way (signing, memory): no compiler or linker said a word. Then once more, alone, from nothing.
  if (( ${#PLATFORMS} > 1 )) && ! grep -qE ":[0-9]+:[0-9]+: (fatal )?error: |linker command failed" "$LOGDIR/archive-$p.log"; then
    print -P "%F{yellow}The $p archive stopped (exit $CODE[$p]) with no error of the compiler's while both were being built; once more, alone.%f"
    cp "$LOGDIR/archive-$p.log" "$LOGDIR/archive-$p-first-try.log"
    if archive $p && [[ -d "$ARCHIVES/HITList-$p.xcarchive" ]]; then echo "$p: archived"; continue; fi
    archive_errors $p
  fi
  FAILED+=("$p (log: $LOGDIR/archive-$p.log)")
done
if (( ${#FAILED} )); then fail "archive failed: ${(j:, :)FAILED}"; fi

for p in $PLATFORMS; do
  case $p in
    ios)   OUT="$ROOT/build.noindex/ios"; ARTIFACT="$OUT/HITList.ipa" ;;
    macos) OUT="$ROOT/build.noindex/mac"; ARTIFACT="$OUT/HITList.pkg" ;;
  esac
  ARCHIVE="$ARCHIVES/HITList-$p.xcarchive"

  step "Export $p"
  if ! xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist ExportOptions.plist \
       -exportPath "$OUT" -allowProvisioningUpdates > "$LOGDIR/export-$p.log" 2>&1; then
    grep -E "error:|EXPORT FAILED" -A2 "$LOGDIR/export-$p.log" | head -20 || true
    fail "export $p failed (log: $LOGDIR/export-$p.log)"
  fi
  [[ -f "$ARTIFACT" ]] || fail "export $p produced no artifact"

  step "Verify entitlements $p"
  X=$(mktemp -d)
  if [[ $p == ios ]]; then
    unzip -q "$ARTIFACT" -d "$X"; APP="$X/Payload/HITList.app"
  else
    pkgutil --expand-full "$ARTIFACT" "$X/pkg"; APP="$X/pkg/com.trammells.hitlist.pkg/Payload/HITList.app"
  fi
  ENT=$(codesign -d --entitlements :- "$APP" 2>/dev/null)
  echo "$ENT" | grep -q "icloud-container-development-container-identifiers" && fail "development-only CloudKit key present; App Store Connect will reject it"
  echo "$ENT" | grep -q "<string>Production</string>" || fail "icloud-container-environment is not Production"
  echo "$ENT" | grep -q "aps-environment</key><string>production" || fail "push environment is not production"
  if [[ $p == macos ]]; then
    echo "$ENT" | grep -q "com.apple.security.app-sandbox</key><true" || fail "macOS build is not sandboxed"
  fi
  # Siri's phrases (round 39, brief 189's review): Xcode trains them in a build step of its own, and a build that skips
  # the step ships an app whose phrases Siri cannot match, HITList's own included. The iPhone app must carry the trained
  # data (the Mac's build has no such step).
  if [[ $p == ios ]]; then
    [[ -e "$APP/Metadata.appintents/nlu" || -e "$APP/Metadata.appintents/nlu.lzfse" ]] \
      || fail "ios: the app carries no Siri phrase data (Metadata.appintents/nlu), although it was built from an empty folder (log: $LOGDIR/archive-$p.log)"
  fi
  # The extensions ship inside the app: the widgets (0.9.1, brief 74) and the share sheet's "Add to HITList"
  # (0.9.3, brief 90). Each has the app's version and build, its own app group (and sandbox on the Mac), and none
  # of the app's iCloud, push or network keys.
  if [[ $p == ios ]]; then
    PLUGINS="$APP/PlugIns"; INFO_IN=""; APP_INFO="$APP/Info.plist"
  else
    PLUGINS="$APP/Contents/PlugIns"; INFO_IN="Contents/"; APP_INFO="$APP/Contents/Info.plist"
  fi
  # The very build this run is about, not one left from another (round 44, since two are built at once).
  [[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_INFO") ($(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP_INFO"))" == "$MARKETING ($NEXT)" ]] \
    || fail "$p: the app is not version $MARKETING ($NEXT)"
  for ext in HITListWidgets HITListShare; do
    APPEX="$PLUGINS/$ext.appex"; APPEX_INFO="$APPEX/${INFO_IN}Info.plist"
    [[ -d "$APPEX" ]] || fail "$p: $ext is missing from the app"
    for key in CFBundleShortVersionString CFBundleVersion; do
      [[ "$(/usr/libexec/PlistBuddy -c "Print :$key" "$APPEX_INFO")" == "$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP_INFO")" ]] \
        || fail "$p: $ext's $key differs from the app's"
    done
    XENT=$(codesign -d --entitlements :- "$APPEX" 2>/dev/null)
    echo "$XENT" | grep -q "com.apple.security.application-groups" || fail "$p: $ext has no app group"
    echo "$XENT" | grep -qE "icloud-container|aps-environment|network.client" && fail "$p: $ext carries iCloud, push or network keys"
    if [[ $p == macos ]]; then
      echo "$XENT" | grep -q "com.apple.security.app-sandbox</key><true" || fail "macOS $ext is not sandboxed"
    fi
    # A Debug side store's name must never ship (briefs 81 and 90).
    SUFFIX=$(/usr/libexec/PlistBuddy -c "Print :HITListWidgetSuffix" "$APPEX_INFO" 2>/dev/null || true)
    [[ -z "$SUFFIX" ]] || fail "$p: $ext was built for the side store '$SUFFIX'"
  done
  # The share extension: offered for a page, a link or text only (App Review rejects a rule that is always true),
  # and on iOS it carries the script Safari runs to hand over the page's title and selection.
  SHARE_INFO="$PLUGINS/HITListShare.appex/${INFO_IN}Info.plist"
  [[ "$(/usr/libexec/PlistBuddy -c "Print :NSExtension:NSExtensionPointIdentifier" "$SHARE_INFO" 2>/dev/null)" == "com.apple.share-services" ]] \
    || fail "$p: HITListShare is not a share extension"
  /usr/libexec/PlistBuddy -c "Print :NSExtension:NSExtensionAttributes:NSExtensionActivationRule" "$SHARE_INFO" 2>/dev/null | grep -q "^Dict" \
    || fail "$p: HITListShare's activation rule is not a dictionary"
  if [[ $p == ios ]]; then
    [[ -f "$PLUGINS/HITListShare.appex/ShareJavaScript.js" ]] || fail "ios: HITListShare has no ShareJavaScript.js"
  fi
  echo "ok: $(ls -la "$ARTIFACT" | awk '{print $5}') bytes"
done
rm -rf "$ARCHIVE_BUILD"

# ---- upload -------------------------------------------------------------------------------------
if (( UPLOAD )); then
  # From here on the build number may be used up: it is never taken back.
  CHANGED=0; UPLOADING=1
  for p in $PLATFORMS; do
    case $p in
      ios)   ARTIFACT="$ROOT/build.noindex/ios/HITList.ipa" ;;
      macos) ARTIFACT="$ROOT/build.noindex/mac/HITList.pkg" ;;
    esac
    step "Upload $p"
    LOG=$(mktemp)
    if xcrun altool --upload-app -f "$ARTIFACT" -t "$p" --apiKey "$KEY_ID" --apiIssuer "$ISSUER_ID" >"$LOG" 2>&1; then
      grep -E "Delivery UUID" "$LOG" || true
    else
      grep -E "ERROR|description" "$LOG" || cat "$LOG"
      fail "upload $p failed"
    fi
  done
fi

# ---- commit + tag -------------------------------------------------------------------------------
CHANGED=0
if (( BUMP )); then
  step "Commit and tag build $NEXT"
  if [[ -n "$NEW_VERSION" ]]; then
    # "## 0.2.0" becomes "## 0.2.0 — build 6, 2026-11-01" so the changelog says what shipped when.
    sed -i '' -E "s/^## $NEW_VERSION\$/## $NEW_VERSION — build $NEXT, $(date +%Y-%m-%d)/" CHANGELOG.md
    git add CHANGELOG.md
  elif [[ -n "$BUILD_HEADING" ]]; then
    # "## 0.9.0 (21)" becomes "## 0.9.0 (21) — 2026-11-10". Matched as a whole line, so nothing else changes.
    STAMPED="$BUILD_HEADING — $(date +%Y-%m-%d)"
    awk -v from="$BUILD_HEADING" -v to="$STAMPED" '$0 == from { print to; next } { print }' CHANGELOG.md > CHANGELOG.md.tmp
    mv CHANGELOG.md.tmp CHANGELOG.md
    grep -qxF "$STAMPED" CHANGELOG.md || fail "could not stamp '$BUILD_HEADING' in CHANGELOG.md"
    git add CHANGELOG.md
  fi
  # The Mac app's update dot (brief 186) learns of a release from this file on the project's site
  # (docs/ is the GitHub Pages site: https://aeronyx.github.io/HITList/version.json): the version and build just
  # uploaded, and when. It goes out with the push that carries the tag. The app believes it only once it is thirty
  # minutes old, by which time TestFlight has the build, and counts it only when it is newer than itself. Written
  # only after a real upload: a file naming a build nobody can get would light the dot on every Mac for nothing.
  # And only when the Mac's build was among the uploads (round 39, a review of the dot): an iPhone-only release
  # would otherwise tell every Mac that a version is out which TestFlight never offers there.
  if (( UPLOAD )) && (( ${PLATFORMS[(Ie)macos]} )); then
    printf '{"version": "%s", "build": %s, "released": "%s"}\n' "$MARKETING" "$NEXT" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > docs/version.json
    git add docs/version.json
  fi
  # The bump regenerates the project and Info.plist; commit them with it so the tag is reproducible.
  git add project.yml HITList.xcodeproj HITList/Info.plist
  git commit -q -m "Release $MARKETING ($NEXT)

Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>"
  git tag -f "build-$NEXT"
  echo "tagged build-$NEXT"
  if [[ -n "$NEW_VERSION" ]]; then
    git tag -f "v$NEW_VERSION"
    echo "tagged v$NEW_VERSION"
  fi
fi
UPLOADING=0

tell_times
print -P "\n%F{green}Done. Version $MARKETING build $NEXT.%f"

if (( SECOND_TRY )); then
  print -P "\n%F{yellow}Worth telling Claude: a test passed only on its second try. Its name is above, with what it said, and in build.noindex/logs/second-tries.log.%f"
fi
