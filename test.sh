#!/bin/bash
#
# اختبارات منطق خُطاي وبياناته: ./test.sh
#
# تعمل على مجلد مؤقت يُنشأ لكل تشغيل، ولا تلمس بياناتك الحقيقية.
# لا تغطي الواجهة ولا الإشعارات ولا iCloud ولا ردود النموذج.
#
set -euo pipefail
cd "$(dirname "$0")"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/khutai-tests.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$WORK_DIR/home"

echo "── بناء الاختبارات ──"
swiftc -swift-version 6 -parse-as-library -suppress-warnings -D KHUTAI_TESTS \
  Shared/PlannerData.swift \
  LotusPlanner/Scheduler.swift \
  LotusPlanner/LearningLogic.swift \
  LotusPlanner/TaskListLogic.swift \
  LotusPlanner/LearningBook.swift \
  Tests/LogicTests.swift \
  -o "$WORK_DIR/logic-tests"

echo "── التشغيل ──"
KHUTAI_TEST_HOME="$WORK_DIR/home" "$WORK_DIR/logic-tests"
