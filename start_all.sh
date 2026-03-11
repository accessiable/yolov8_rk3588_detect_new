#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

RUNTIME_DIR="$ROOT_DIR/.runtime"
mkdir -p "$RUNTIME_DIR"

PIPELINE_PID_FILE="$RUNTIME_DIR/pipeline.pid"
RELAY_PID_FILE="$RUNTIME_DIR/relay.pid"
WATCHDOG_PID_FILE="$RUNTIME_DIR/watchdog.pid"
PIPELINE_LOG="${PIPELINE_LOG:-$ROOT_DIR/run_full_pipeline.log}"
RELAY_LOG="${RELAY_LOG:-$ROOT_DIR/relay_rtmp.log}"
WATCHDOG_LOG="${WATCHDOG_LOG:-$ROOT_DIR/start_all_watchdog.log}"
HEALTHCHECK_INTERVAL_SEC="${HEALTHCHECK_INTERVAL_SEC:-10}"

SRC_RTMP="${SRC_RTMP:-rtmp://192.168.5.6:1935/live/test}"

is_alive() {
  local pid="$1"
  kill -0 "$pid" 2>/dev/null
}

read_pid() {
  local file="$1"
  [[ -f "$file" ]] || return 1
  cat "$file"
}

start_pipeline() {
  local pid
  if pid="$(read_pid "$PIPELINE_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] pipeline already running pid=$pid"
    return 0
  fi

  echo "[start_all] starting pipeline..."
  nohup bash -c 'tail -f /dev/null | bash "$1"' _ "$ROOT_DIR/run_full_pipeline.sh" > "$PIPELINE_LOG" 2>&1 &
  pid=$!
  echo "$pid" > "$PIPELINE_PID_FILE"

  sleep 2
  if is_alive "$pid"; then
    echo "[start_all] pipeline started pid=$pid log=$PIPELINE_LOG"
    return 0
  fi

  echo "[start_all] pipeline failed to start. recent log:"
  tail -n 80 "$PIPELINE_LOG" || true
  return 1
}

wait_source_ready() {
  local max_wait_sec="${SOURCE_WAIT_SEC:-30}"
  local i
  echo "[start_all] waiting source ready: $SRC_RTMP (max ${max_wait_sec}s)"
  for ((i=1; i<=max_wait_sec; i++)); do
    if timeout 3s ffmpeg -hide_banner -loglevel error -i "$SRC_RTMP" -t 1 -f null - >/dev/null 2>&1; then
      echo "[start_all] source is ready"
      return 0
    fi
    sleep 1
  done
  echo "[start_all] source not ready yet, relay will still start and auto-retry"
  return 1
}

start_relay() {
  local pid
  if pid="$(read_pid "$RELAY_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] relay already running pid=$pid"
    return 0
  fi

  echo "[start_all] starting relay..."
  nohup bash "$ROOT_DIR/relay_rtmp.sh" > "$RELAY_LOG" 2>&1 &
  pid=$!
  echo "$pid" > "$RELAY_PID_FILE"

  sleep 2
  if is_alive "$pid"; then
    echo "[start_all] relay started pid=$pid log=$RELAY_LOG"
    return 0
  fi

  echo "[start_all] relay failed to start. recent log:"
  tail -n 80 "$RELAY_LOG" || true
  return 1
}

watchdog_loop() {
  echo "[start_all] watchdog started interval=${HEALTHCHECK_INTERVAL_SEC}s" | tee -a "$WATCHDOG_LOG"
  while true; do
    sleep "$HEALTHCHECK_INTERVAL_SEC"

    local relay_pid=""
    if relay_pid="$(read_pid "$RELAY_PID_FILE" 2>/dev/null)" && is_alive "$relay_pid"; then
      continue
    fi

    echo "[$(date '+%F %T')] [watchdog] relay not running, restarting..." | tee -a "$WATCHDOG_LOG"
    if start_relay; then
      echo "[$(date '+%F %T')] [watchdog] relay restart ok" | tee -a "$WATCHDOG_LOG"
    else
      echo "[$(date '+%F %T')] [watchdog] relay restart failed" | tee -a "$WATCHDOG_LOG"
    fi
  done
}

start_watchdog() {
  local pid
  if pid="$(read_pid "$WATCHDOG_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] watchdog already running pid=$pid"
    return 0
  fi

  echo "[start_all] starting watchdog..."
  nohup bash "$ROOT_DIR/start_all.sh" __watchdog > "$WATCHDOG_LOG" 2>&1 &
  pid=$!
  echo "$pid" > "$WATCHDOG_PID_FILE"

  sleep 1
  if is_alive "$pid"; then
    echo "[start_all] watchdog started pid=$pid log=$WATCHDOG_LOG"
    return 0
  fi

  echo "[start_all] watchdog failed to start. recent log:"
  tail -n 80 "$WATCHDOG_LOG" || true
  return 1
}

stop_watchdog() {
  local pid
  if pid="$(read_pid "$WATCHDOG_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] stopping watchdog pid=$pid"
    kill "$pid" || true
    sleep 1
    is_alive "$pid" && kill -9 "$pid" || true
  fi
  rm -f "$WATCHDOG_PID_FILE"
}

status_all() {
  local pid
  echo "[start_all] status"

  if pid="$(read_pid "$PIPELINE_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "  pipeline: running pid=$pid"
  else
    echo "  pipeline: stopped"
  fi

  if pid="$(read_pid "$RELAY_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "  relay:    running pid=$pid"
  else
    echo "  relay:    stopped"
  fi

  if pid="$(read_pid "$WATCHDOG_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "  watchdog: running pid=$pid interval=${HEALTHCHECK_INTERVAL_SEC}s"
  else
    echo "  watchdog: stopped"
  fi

  echo "  source:   $SRC_RTMP"
  if timeout 3s ffmpeg -hide_banner -loglevel error -i "$SRC_RTMP" -t 1 -f null - >/dev/null 2>&1; then
    echo "  source probe: OK"
  else
    echo "  source probe: NOT READY"
  fi

  echo "  logs:"
  echo "    pipeline -> $PIPELINE_LOG"
  echo "    relay    -> $RELAY_LOG"
}

stop_all() {
  local pid

  stop_watchdog

  if pid="$(read_pid "$RELAY_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] stopping relay pid=$pid"
    kill "$pid" || true
    sleep 1
    is_alive "$pid" && kill -9 "$pid" || true
  fi
  rm -f "$RELAY_PID_FILE"

  if pid="$(read_pid "$PIPELINE_PID_FILE" 2>/dev/null)" && is_alive "$pid"; then
    echo "[start_all] stopping pipeline pid=$pid"
    kill "$pid" || true
    sleep 1
    is_alive "$pid" && kill -9 "$pid" || true
  fi
  rm -f "$PIPELINE_PID_FILE"

  echo "[start_all] stopped"
}

start_all() {
  start_pipeline
  wait_source_ready || true
  start_relay
  start_watchdog

  sleep 3
  echo "[start_all] quick health check"
  status_all
  echo "[start_all] done"
}

cmd="${1:-start}"
case "$cmd" in
  __watchdog)
    watchdog_loop
    ;;
  start)
    start_all
    ;;
  stop)
    stop_all
    ;;
  status)
    status_all
    ;;
  restart)
    stop_all
    start_all
    ;;
  *)
    echo "Usage: $0 {start|stop|status|restart}"
    exit 1
    ;;
esac
