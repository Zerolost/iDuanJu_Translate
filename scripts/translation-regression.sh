set -euo pipefail
VALIDATION_DIR="${RUNNER_TEMP:?}/translation-validation"
READABLE_DIR="${RUNNER_TEMP:?}/translation-readable"
RESULT="$VALIDATION_DIR/tests.xcresult"
SUMMARY="$READABLE_DIR/test-results-summary.json"
ATTACHMENTS="$READABLE_DIR/attachments"
mkdir -p "$VALIDATION_DIR" "$READABLE_DIR" "$ATTACHMENTS"
PHASE="${1:-all}"
case "$PHASE" in
  build|test|all) ;;
  *) exit 2 ;;
esac
exec > >(tee -a "$VALIDATION_DIR/tests.log" | python3 -u -c 'import sys,re
pattern = re.compile(r"^Test (Suite|Case)|^Testing |^Executed |^[*][*]|error:|failed|^STV:|^Resolved source packages|^Resolve Package Graph|^Fetching |fatal error|^Build target|^Ld ")
for line in sys.stdin:
  if pattern.search(line): print(line[:1200].rstrip())') 2>&1
finish_validation() {
  local status=$?
  trap - EXIT
  set +e
  printf '%s\n' "$status" > "$READABLE_DIR/exit-code.txt"
  if [ -d "$RESULT" ]; then
    xcrun xcresulttool get test-results summary --help > "$READABLE_DIR/xcresulttool-help.txt" 2>&1
    xcrun xcresulttool get test-results tests --help >> "$READABLE_DIR/xcresulttool-help.txt" 2>&1
    xcrun xcresulttool export attachments --help >> "$READABLE_DIR/xcresulttool-help.txt" 2>&1
    xcrun xcresulttool get test-results summary --path "$RESULT" > "$SUMMARY" 2> "$READABLE_DIR/export.log"
    printf 'summary export exit: %s\n' "$?" >> "$READABLE_DIR/export.log"
    xcrun xcresulttool get test-results tests --path "$RESULT" > "$READABLE_DIR/test-results-tests.json" 2>> "$READABLE_DIR/export.log"
    printf 'tests export exit: %s\n' "$?" >> "$READABLE_DIR/export.log"
    xcrun xcresulttool export attachments --path "$RESULT" --output-path "$ATTACHMENTS" >> "$READABLE_DIR/export.log" 2>&1
    printf 'attachments export exit: %s\n' "$?" >> "$READABLE_DIR/export.log"
  else
    printf 'No xcresult was created; inspect tests.log for setup or build failure.\n' > "$READABLE_DIR/export.log"
  fi
  exit "$status"
}
trap finish_validation EXIT
if [[ "$PHASE" != test ]]; then xcodegen generate; fi
SDK_VERSION=$(xcrun --sdk iphonesimulator --show-sdk-version)
SIM_INFO=$(xcrun simctl list devices available -j | python3 -c 'import json,re,sys; sdk=tuple(map(int,sys.argv[1].split("."))); data=json.load(sys.stdin); choices=[]
for runtime,devices in data.get("devices",{}).items():
 match=re.search(r"iOS-(\d+)-(\d+)",runtime)
 if not match: continue
 version=tuple(map(int,match.groups()))
 if version>sdk: continue
 for device in devices:
  if device.get("isAvailable",True) and device.get("name","").startswith("iPhone"): choices.append((version,device.get("name",""),device.get("udid",""),device.get("state","")))
if not choices: raise SystemExit("No available iPhone simulator at or below iOS SDK "+sys.argv[1])
version,name,udid,state=max(choices,key=lambda item:(item[0],item[1],item[2])); print(udid+"\t"+state)' "$SDK_VERSION")
SIM=${SIM_INFO%%$'\t'*}
STATE=${SIM_INFO#*$'\t'}
printf 'Testing SDK %s on simulator %s (%s)\n' "$SDK_VERSION" "$SIM" "$STATE"
if [ "$STATE" != "Booted" ]; then xcrun simctl boot "$SIM" || true; fi
python3 -c 'import subprocess,sys; subprocess.run(["xcrun","simctl","bootstatus",sys.argv[1],"-b"],check=True,timeout=600)' "$SIM"
TEST_SELECTION=(
  -only-testing:STVTests/AppUpdaterTests
  -only-testing:STVTests/NovelTranslationClientTests
  -only-testing:STVTests/NovelTranslationStreamingTests
  -only-testing:STVTests/NovelTranslationMultimodalTests
  -only-testing:STVTests/NovelTranslationSpeechClientTests
  -only-testing:STVTests/NovelSpeechSegmentsTests
  -only-testing:STVTests/NovelSpeechPlaybackTests
  -only-testing:STVTests/NovelTranslationModelTests
  -only-testing:STVTests/NovelTranslationRuntimeTests
  -only-testing:STVTests/NovelTranslationPagerTests
  -only-testing:STVTests/NovelMetadataTranslationTests
  -only-testing:STVTests/MangaTranslationTests
  -only-testing:STVTests/MangaTranslationGeometryTests
  -only-testing:STVTests/MangaTranslationPolicyTests
  -only-testing:STVTests/MangaTranslationVisionTests
  -only-testing:STVTests/MangaTranslationQueueTests
  -only-testing:STVTests/NovelReaderPerformanceTests
  -only-testing:STVUITests/MangaTranslationUITests
  -only-testing:STVTests/NovelTranslationProgressUITests
)
if [ -f STVTests/NovelMetadataPipelineTests.swift ]; then
  TEST_SELECTION+=(-only-testing:STVTests/NovelMetadataPipelineTests)
fi
ACTION=test
if [[ "$PHASE" == build ]]; then
  ACTION=build-for-testing
  RESULT="$VALIDATION_DIR/build.xcresult"
  trap - EXIT
elif [[ "$PHASE" == test ]]; then
  ACTION=test-without-building
fi
printf 'STV: %s on %s\n' "$ACTION" "$SIM"
xcodebuild \
  -project STV.xcodeproj \
  -scheme STV \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$SIM" \
  -derivedDataPath DerivedDataRelease \
  -resultBundlePath "$RESULT" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGNING_REQUIRED=NO \
  ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES=YES \
  ENABLE_DEBUG_DYLIB=NO \
  DEAD_CODE_STRIPPING=YES \
  -parallel-testing-enabled NO \
  -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 180 \
  -maximum-test-execution-time-allowance 600 \
  "${TEST_SELECTION[@]}" \
  "$ACTION"
