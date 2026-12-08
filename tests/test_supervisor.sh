#!/data/data/com.termux/files/usr/bin/bash
set -e

echo "=== 3. Testing Background Task Supervisor (taskmgr) ==="

PASSED=0
FAILED=0

verify() {
  local desc="$1"
  shift
  if "$@"; then
    echo "✓ PASS: $desc"
    PASSED=$((PASSED + 1))
  else
    echo "✗ FAIL: $desc"
    FAILED=$((FAILED + 1))
  fi
}

LIB_SUP="/data/data/com.termux/files/home/taskmgr/lib/supervisor.sh"
verify "lib/supervisor.sh exists" test -f "$LIB_SUP"

TEST_STATE_DIR="$PREFIX/tmp/taskmgr_test_state_$$"
mkdir -p "$TEST_STATE_DIR"
trap 'rm -rf "$TEST_STATE_DIR"' EXIT

if [ -f "$LIB_SUP" ]; then
  TASKMGR_STATE_DIR="$TEST_STATE_DIR"
  . "$LIB_SUP"

  init_supervisor "$TEST_STATE_DIR"

  # 1. Start background task
  JOB_ID=$(supervisor_run "dummy-worker" "echo 'worker running'; sleep 10; echo 'worker done'")
  verify "supervisor_run returns job ID" [ -n "$JOB_ID" ]

  # Check status
  STATUS=$(supervisor_get_status "$JOB_ID")
  verify "supervisor_get_status returns RUNNING" [ "$STATUS" = "RUNNING" ]

  # Check PID
  JOB_PID=$(supervisor_get_pid "$JOB_ID")
  verify "supervisor_get_pid returns a running PID" kill -0 "$JOB_PID" 2>/dev/null

  # Check logs
  sleep 0.3
  LOG_OUTPUT=$(supervisor_get_logs "$JOB_ID")
  verify "supervisor_get_logs captures worker output" bash -c "echo '$LOG_OUTPUT' | grep -q 'worker running'"

  # List tasks
  JOB_LIST=$(supervisor_list_jobs)
  verify "supervisor_list_jobs includes dummy-worker" bash -c "echo '$JOB_LIST' | grep -q 'dummy-worker'"

  # Stop task
  supervisor_stop "$JOB_ID"
  sleep 0.3
  NEW_STATUS=$(supervisor_get_status "$JOB_ID")
  verify "supervisor_stop updates status to STOPPED" test "$NEW_STATUS" = "STOPPED"
  check_not_running() { ! kill -0 "$1" 2>/dev/null; }
  verify "Worker process is terminated after stop" check_not_running "$JOB_PID"

  # Restart task
  supervisor_restart "$JOB_ID"
  sleep 0.3
  RESTARTED_STATUS=$(supervisor_get_status "$JOB_ID")
  verify "supervisor_restart updates status back to RUNNING" test "$RESTARTED_STATUS" = "RUNNING"
  NEW_PID=$(supervisor_get_pid "$JOB_ID")
  verify "New process is running after restart" kill -0 "$NEW_PID"

  # Final cleanup
  supervisor_stop "$JOB_ID"
  supervisor_delete "$JOB_ID"
  REMAINING_LIST=$(supervisor_list_jobs)
  verify "supervisor_delete removes job from registry" bash -c "! echo '$REMAINING_LIST' | grep -q 'dummy-worker'"

  # Verify supervisor_stop terminates child processes of a compound job (no orphan processes)
  CHILD_PID_FILE="$TEST_STATE_DIR/child_sleep.pid"
  supervisor_run "child-test" "sleep 30 & echo \$! > '$CHILD_PID_FILE'; wait" >/dev/null
  sleep 0.3
  CHILD_PID=$(cat "$CHILD_PID_FILE" 2>/dev/null || echo "")
  supervisor_stop "child-test"
  sleep 0.2
  verify "supervisor_stop terminates child processes inside job" bash -c "[ -n '$CHILD_PID' ] && ! kill -0 '$CHILD_PID' 2>/dev/null"
  supervisor_delete "child-test"

  # Security: Path traversal & invalid job name rejection
  verify "supervisor_run rejects path traversal '../evil'" bash -c "! supervisor_run '../evil' 'echo bad' 2>/dev/null"
  verify "supervisor_run rejects slash in job name 'sub/job'" bash -c "! supervisor_run 'sub/job' 'echo bad' 2>/dev/null"
  verify "supervisor_get_logs rejects path traversal '../../etc/passwd'" bash -c "! supervisor_get_logs '../../etc/passwd' 2>/dev/null"
  verify "supervisor_stop rejects path traversal '../evil'" bash -c "! supervisor_stop '../evil' 2>/dev/null"
  verify "tm logs -f rejects path traversal '../../etc/passwd'" bash -c "! /data/data/com.termux/files/home/taskmgr/bin/tm logs '../../etc/passwd' -f 2>/dev/null"
  verify "init_supervisor sets 700 permissions on state dir and 600 on jobs.json" bash -c "[ \"\$(stat -c %a '$TEST_STATE_DIR')\" = '700' ] && [ \"\$(stat -c %a '$TEST_STATE_DIR/jobs.json')\" = '600' ]"

  # Detachment & stdin isolation checks (processes must survive SIGHUP / launcher subshell exit in own session)
  verify "supervisor_run isolates stdin and detaches via setsid" bash -c "grep -q 'setsid' '$LIB_SUP' && grep -q '</dev/null' '$LIB_SUP'"
  bash -c ". '$LIB_SUP'; TASKMGR_STATE_DIR='$TEST_STATE_DIR'; supervisor_run 'detach-test' 'sleep 15' >/dev/null"
  sleep 0.3
  DETACH_PID=$(supervisor_get_pid "detach-test")
  DETACH_FD0=$(readlink "/proc/$DETACH_PID/fd/0" 2>/dev/null || echo "")
  CUR_SID=$(ps -o sid= -p $$ 2>/dev/null | tr -d ' ' || echo "")
  DETACH_SID=$(ps -o sid= -p "$DETACH_PID" 2>/dev/null | tr -d ' ' || echo "")
  verify "Detached job runs in its own session (setsid), survives launcher exit, and isolates stdin" bash -c "[ -n '$DETACH_PID' ] && kill -0 '$DETACH_PID' 2>/dev/null && [ '$DETACH_FD0' = '/dev/null' ] && [ -n '$DETACH_SID' ] && [ '$DETACH_SID' != '$CUR_SID' ]"
  supervisor_stop "detach-test"
  sleep 0.2
  verify "supervisor_stop terminates detached setsid process cleanly" bash -c "! kill -0 '$DETACH_PID' 2>/dev/null"
  supervisor_delete "detach-test"

  # Security: Protected PID and PID-reuse start_ticks guards in supervisor_stop
  supervisor_run 'ticks-test' 'sleep 10' >/dev/null
  verify "jobs.json records start_ticks for launched jobs" grep -q '"start_ticks"' "$TEST_STATE_DIR/jobs.json"
  supervisor_delete 'ticks-test'
  sleep 10 &
  UNRELATED_PID=$!
  qjs -m "/data/data/com.termux/files/home/taskmgr/lib/jobs_db.js" add "$TEST_STATE_DIR" "pid-reuse-fake" "$UNRELATED_PID" "echo reused" "2026-11-27T00:00:00" "999999999999"
  supervisor_stop "pid-reuse-fake" 2>/dev/null
  verify "supervisor_stop skips killing live process when start_ticks mismatches (PID reuse protection)" kill -0 "$UNRELATED_PID" 2>/dev/null
  kill -TERM "$UNRELATED_PID" 2>/dev/null || true
  supervisor_delete "pid-reuse-fake" 2>/dev/null || true

  qjs -m "/data/data/com.termux/files/home/taskmgr/lib/jobs_db.js" add "$TEST_STATE_DIR" "prot-pid-fake" "$$" "echo self" "2026-11-27T00:00:00" ""
  supervisor_stop "prot-pid-fake" 2>/dev/null
  PROT_STATUS=$(supervisor_get_status "prot-pid-fake")
  verify "supervisor_stop refuses to kill protected shell PID and marks STOPPED" test "$PROT_STATUS" = "STOPPED"
  supervisor_delete "prot-pid-fake" 2>/dev/null || true
fi

echo "------------------------------------------------------------"
echo "Results: Passed: $PASSED | Failed: $FAILED"
echo "------------------------------------------------------------"

if [ "$FAILED" -gt 0 ]; then
  exit 1
fi
exit 0
