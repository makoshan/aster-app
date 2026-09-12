#!/usr/bin/env bash
# 硬门禁：失败就是失败，CI 红了不准合。
#
# 这里只放「能被机器判定、且今天已经成立」的不变量。
# 不放风格偏好 —— 那些属于 AGENTS.md 的软规则，软规则 agent 会忘，所以不当唯一门禁。
#
# 用法：
#   scripts/check-hard.sh            # 全部
#   scripts/check-hard.sh core       # 只跑 AsterCore 构建+测试
#   scripts/check-hard.sh purity     # 只跑架构纯度
#   scripts/check-hard.sh secrets    # 只跑密钥扫描
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WHICH="${1:-all}"
FAILED=0

red()  { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green(){ printf '\033[32m%s\033[0m\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }

fail() { red "FAIL: $*"; FAILED=1; }

# ---------------------------------------------------------------------------
# 1. 架构纯度：AsterCore 是纯逻辑层，不许依赖 UI / 平台能力框架。
#
# 2026-09-12 实测：AsterCore/Sources 47 个文件只 import Foundation(47) + CryptoKit(3)，
# 零 UIKit/SwiftUI/HealthKit/CoreBluetooth。这条今天成立，所以可以做硬约束。
# 它防的是：平台能力悄悄渗进核心层，导致核心逻辑没法单测、没法跨端复用。
# 平台能力属于 app 层（Aster/Aster/*Service.swift）。
# ---------------------------------------------------------------------------
check_purity() {
  step "架构纯度：AsterCore 不依赖 UI / 平台框架"
  local banned='^[[:space:]]*import[[:space:]]+(UIKit|SwiftUI|AppKit|HealthKit|CoreBluetooth|WatchKit)\b'
  local hits
  hits="$(grep -rnE "$banned" "$ROOT/AsterCore/Sources" 2>/dev/null || true)"
  if [[ -n "$hits" ]]; then
    fail "AsterCore 引入了 UI/平台框架，核心层必须保持纯逻辑："
    echo "$hits" >&2
    red "  修法：把平台相关代码挪到 app 层（Aster/Aster/），核心层只收数据、不碰框架。"
  else
    green "OK：AsterCore 只依赖 Foundation/CryptoKit 等纯逻辑库"
  fi
}

# ---------------------------------------------------------------------------
# 2. AsterCore 构建 + 测试。
#
# 关键：swift test 退出码 0 不等于测试跑过了 —— 被 skip 也是 0。
# 这条教训来自 Aster/scripts/run_coach_e2e.sh（xcodebuild 同样的坑）。
# 只看退出码，会把「这条测试根本没跑」报成「通过」，然后半年没人发现。
# ---------------------------------------------------------------------------
check_core() {
  step "AsterCore：swift build + swift test"
  local log; log="$(mktemp -t aster-core-test)"

  ( cd "$ROOT/AsterCore" && swift build 2>&1 ) | tee "$log"
  local build_status=${PIPESTATUS[0]}
  if (( build_status != 0 )); then
    fail "AsterCore 构建失败。相关行："
    grep -nE "error:" "$log" | tail -20 >&2 || true
    red "  完整日志：$log"
    return
  fi

  ( cd "$ROOT/AsterCore" && swift test 2>&1 ) | tee "$log"
  local test_status=${PIPESTATUS[0]}
  if (( test_status != 0 )); then
    fail "AsterCore 测试失败。相关行："
    grep -nE "(error:|XCTAssert|failed)" "$log" | tail -20 >&2 || true
    red "  完整日志：$log"
    return
  fi

  # 退出码 0 不等于跑过了。
  #
  # 注意：模式必须用框架自己的输出标记，不能只匹配 "skipped" ——
  # 本仓有测试名字里就带 skipped（如 "a day ... are both skipped"），
  # 宽松匹配会把正常通过的测试误报成跳过。
  if grep -qE "(XCTSkip|Test Case '[^']*' skipped|^[[:space:]]*⊘)" "$log"; then
    fail "有测试被跳过了，跳过不是通过："
    grep -nE "(XCTSkip|Test Case '[^']*' skipped|^[[:space:]]*⊘)" "$log" | tail -20 >&2 || true
    red "  修法：要么让它真跑起来，要么删掉这条测试。别留一条永远绿的假测试。"
    red "  完整日志：$log"
    return
  fi

  # 也要确认真的执行了用例，而不是一个空套件。
  # 本仓用 swift-testing（汇总行 "Test run with N tests in M suites passed"）；
  # 纯 swift-testing 仓里 XCTest 那行恒为 "Executed 0 tests"，所以两种格式都要认，
  # 任一给出正数即可。只认 XCTest 格式会把 743 个通过的测试误判成「一个没跑」。
  local swift_testing_count xctest_count
  swift_testing_count="$(grep -oE "Test run with [0-9]+ test" "$log" | grep -oE "[0-9]+" | tail -1)"
  xctest_count="$(grep -oE "Executed [0-9]+ test" "$log" | grep -oE "[0-9]+" | tail -1)"
  if (( ${swift_testing_count:-0} == 0 && ${xctest_count:-0} == 0 )); then
    fail "没有检测到任何被执行的测试用例（可能测试目标没被发现）。"
    red "  完整日志：$log"
    return
  fi

  green "OK：AsterCore 构建通过、测试通过、无跳过（执行 ${swift_testing_count:-$xctest_count} 个用例）"
  rm -f "$log"
}

# ---------------------------------------------------------------------------
# 3. 密钥扫描：不许把真实密钥提交进仓。
# ---------------------------------------------------------------------------
check_secrets() {
  step "密钥扫描"
  local pat='(sk-[A-Za-z0-9]{20,}|AIza[A-Za-z0-9_-]{30,}|api[_-]?[kK]ey[[:space:]]*=[[:space:]]*"[A-Za-z0-9_-]{16,}")'
  local hits
  hits="$(grep -rnE "$pat" --include='*.swift' --include='*.plist' --include='*.json' --include='*.sh' \
            "$ROOT/Aster" "$ROOT/AsterCore" "$ROOT/scripts" 2>/dev/null || true)"
  if [[ -n "$hits" ]]; then
    fail "疑似硬编码密钥，不许提交："
    echo "$hits" | sed -E 's/(sk-[A-Za-z0-9]{6})[A-Za-z0-9]+/\1…/g' >&2
    red "  修法：走环境变量或 Keychain，别写进代码。"
  else
    green "OK：未发现硬编码密钥"
  fi
}

case "$WHICH" in
  purity)  check_purity ;;
  core)    check_core ;;
  secrets) check_secrets ;;
  all)     check_purity; check_secrets; check_core ;;
  *) red "未知参数：$WHICH（可用：all|purity|core|secrets）"; exit 2 ;;
esac

echo
if (( FAILED )); then
  red "硬门禁未通过。上面每条都给了修法，修完再跑一次。"
  exit 1
fi
green "硬门禁全部通过。"
