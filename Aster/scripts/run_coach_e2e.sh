#!/usr/bin/env bash
# Coach 流式回复的端到端验收。
#
# 这个脚本存在的唯一理由：`xcodebuild` 遇到 XCTSkip 照样 exit 0。
# 只看退出码，会把「这条测试根本没跑」报成「通过」，然后半年没人发现。
# 见文件末尾的 skip 检测。
set -uo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCHEME="Aster"
BUNDLE_ID="org.example.aster"
TEST_ID="AsterUITests/CoachStreamingUITests/testCoachStreamsAReplyAfterSendingAPrompt"
SIMULATOR="${ASTER_E2E_SIMULATOR:-iPhone 17 Pro}"
DERIVED="${ASTER_E2E_DERIVED_DATA:-$PROJECT_DIR/build-sim}"
CONFIG_PATH="${TMPDIR:-/tmp}aster_coach_e2e_config.env"
XCODEBUILD_LOG="$(mktemp -t aster-coach-e2e)"

cleanup() {
  local ec=$?
  rm -f "$CONFIG_PATH"
  xcrun simctl uninstall booted "$BUNDLE_ID" >/dev/null 2>&1 || true
  exit "$ec"
}
trap cleanup EXIT INT TERM

# 配置走两条通道：这个文件打底，进程环境覆盖。
# xcodebuild 往模拟器里的 UI test runner 转发 env 并不总是可靠，文件是兜底。
{
  echo "ASTER_E2E_COACH_ENABLED=1"
  [[ -n "${ASTER_E2E_COACH_PROMPT:-}" ]] && echo "ASTER_E2E_COACH_PROMPT=${ASTER_E2E_COACH_PROMPT}"
} > "$CONFIG_PATH"

# 回到确定的首启状态，否则上一轮的对话历史会污染断言。
xcrun simctl uninstall booted "$BUNDLE_ID" >/dev/null 2>&1 || true

echo "==> 跑 $TEST_ID（模拟器：$SIMULATOR）"
xcodebuild test \
  -project "$PROJECT_DIR/Aster.xcodeproj" \
  -scheme "$SCHEME" \
  -destination "platform=iOS Simulator,name=$SIMULATOR" \
  -derivedDataPath "$DERIVED" \
  -only-testing:"$TEST_ID" \
  ASTER_E2E_COACH_ENABLED=1 \
  ASTER_E2E_CONFIG_PATH="$CONFIG_PATH" \
  2>&1 | tee "$XCODEBUILD_LOG"
status=${PIPESTATUS[0]}   # 输出过了 tee，$? 是 tee 的退出码

if (( status != 0 )); then
  echo "Coach E2E 失败。相关行：" >&2
  grep -nE "(Test case '.*' failed|XCTAssert|error:|\*\* TEST FAILED \*\*)" \
    "$XCODEBUILD_LOG" | tail -n 20 >&2 || true
  echo "完整日志：$XCODEBUILD_LOG" >&2
  exit "$status"
fi

# 退出码 0 不等于跑过了：XCTSkip 也是 0。
if grep -qE "testCoachStreamsAReplyAfterSendingAPrompt\(\)'? skipped|Test skipped" "$XCODEBUILD_LOG"; then
  echo "Coach E2E 失败：测试被跳过了，不是通过。" >&2
  grep -nE "(skipped on|Test skipped|XCTSkip)" "$XCODEBUILD_LOG" | tail -n 20 >&2 || true
  echo "完整日志：$XCODEBUILD_LOG" >&2
  exit 1
fi

echo "==> Coach E2E 通过（且确认没有被跳过）"
rm -f "$XCODEBUILD_LOG"
