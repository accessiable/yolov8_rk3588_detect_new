#!/usr/bin/env bash
set -euo pipefail

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  echo "[ERROR] Please run this script with: bash run_full_pipeline.sh"
  return 1 2>/dev/null || exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"
RUNTIME_DIR="$ROOT_DIR/.runtime"
mkdir -p "$RUNTIME_DIR"
APP_PID_FILE="$RUNTIME_DIR/yolov8_stream_pool.pid"
SUPERVISOR_PID_FILE="$RUNTIME_DIR/run_full_pipeline.pid"

if [[ -f "$SUPERVISOR_PID_FILE" ]]; then
  old_pid="$(cat "$SUPERVISOR_PID_FILE" 2>/dev/null || true)"
  if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
    old_cmd="$(ps -o cmd= -p "$old_pid" 2>/dev/null || true)"
    if [[ "$old_cmd" == *"run_full_pipeline.sh"* ]]; then
      echo "[INFO] run_full_pipeline is already running. skip duplicate start."
      exit 0
    fi
  fi
fi

echo "$$" > "$SUPERVISOR_PID_FILE"
cleanup_supervisor_pid() {
  cur_pid="$(cat "$SUPERVISOR_PID_FILE" 2>/dev/null || true)"
  if [[ "$cur_pid" == "$$" ]]; then
    rm -f "$SUPERVISOR_PID_FILE"
  fi
}
trap cleanup_supervisor_pid EXIT

pids="$(pgrep -f '/build/yolov8_stream_pool' || true)"
if [[ -n "$pids" ]]; then
  for p in $pids; do
    if [[ "$p" != "$$" ]]; then
      echo "[INFO] run_full_pipeline is already running. skip duplicate start."
      exit 0
    fi
  done
fi

# -----------------------------
# Runtime inputs (override by env)
# -----------------------------
: "${RKNN_MODEL:=./weights/yolov8s.float.rknn}"
: "${RTSP_URL:=rtsp://admin:a3247166458@192.168.5.23:554/Streaming/Channels/101}"
: "${VIDEO_TYPE:=264}"
: "${AUTO_RESTART:=1}"
: "${RESTART_DELAY_SEC:=2}"
: "${MAX_RESTARTS:=0}"  # 0 means infinite
: "${STALL_WATCHDOG:=1}"
: "${STALL_TIMEOUT_SEC:=25}"
: "${STALL_WARMUP_SEC:=90}"

# -----------------------------
# Cloud DB uploader config (override by env)
# -----------------------------
: "${CLOUD_DB_HOST:=rm-cn-htd4o73a000028to.rwlb.rds.aliyuncs.com}"
: "${CLOUD_DB_PORT:=3306}"
: "${CLOUD_DB_USER:=dbuser}"
: "${CLOUD_DB_PASS:=Aa3247166458}"
: "${CLOUD_DB_NAME:=code2026}"
: "${CLOUD_DB_TABLE:=classroom_people_record}"
: "${CLOUD_CLASSROOM_ID:=room101}"
: "${CLOUD_UPLOADER_LOG:=1}"
: "${CLOUD_UPLOAD_INTERVAL_MS:=1000}"

export CLOUD_DB_HOST CLOUD_DB_PORT CLOUD_DB_USER CLOUD_DB_PASS CLOUD_DB_NAME
export CLOUD_DB_TABLE CLOUD_CLASSROOM_ID CLOUD_UPLOADER_LOG CLOUD_UPLOAD_INTERVAL_MS

if [[ ! -f "$RKNN_MODEL" ]]; then
  echo "[ERROR] model not found: $RKNN_MODEL"
  exit 1
fi

echo "[INFO] Root: $ROOT_DIR"
echo "[INFO] Model: $RKNN_MODEL"
echo "[INFO] RTSP: $RTSP_URL"
echo "[INFO] Video type: $VIDEO_TYPE"
echo "[INFO] Auto restart: $AUTO_RESTART"
echo "[INFO] Restart delay(s): $RESTART_DELAY_SEC"
echo "[INFO] Max restarts: $MAX_RESTARTS"
echo "[INFO] Stall watchdog: $STALL_WATCHDOG"
echo "[INFO] Stall timeout(s): $STALL_TIMEOUT_SEC"
echo "[INFO] Stall warmup(s): $STALL_WARMUP_SEC"
echo "[INFO] DB host: $CLOUD_DB_HOST"
echo "[INFO] DB name/table: $CLOUD_DB_NAME/$CLOUD_DB_TABLE"
echo "[INFO] Classroom: $CLOUD_CLASSROOM_ID"
echo "[INFO] Upload interval(ms): $CLOUD_UPLOAD_INTERVAL_MS"

echo "[STEP] CMake configure"
cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug

echo "[STEP] CMake build"
cmake --build build -j"$(nproc)"

echo "[STEP] Cleanup old yolov8_stream_pool"
old_pids="$(pgrep -f '/build/yolov8_stream_pool' || true)"
if [[ -n "$old_pids" ]]; then
  echo "[INFO] found old process(es): $old_pids"
  kill $old_pids || true
  sleep 1
  old_pids="$(pgrep -f '/build/yolov8_stream_pool' || true)"
  if [[ -n "$old_pids" ]]; then
    echo "[WARN] force kill old process(es): $old_pids"
    kill -9 $old_pids || true
  fi
fi

restart_count=0
stop_requested=0
trap 'stop_requested=1' INT TERM
trap '' TSTP

while true; do
  if [[ "$stop_requested" -eq 1 ]]; then
    echo "[INFO] stop signal received, exit run loop"
    break
  fi

  echo "[STEP] Run app"
  app_ec=0

  if [[ "$STALL_WATCHDOG" == "1" ]]; then
    log_pipe="$(mktemp -u /tmp/yolo_app_pipe.XXXXXX)"
    heartbeat_file="$(mktemp /tmp/yolo_heartbeat.XXXXXX)"
    mkfifo "$log_pipe"
    date +%s > "$heartbeat_file"

    {
      while IFS= read -r line; do
        echo "$line"
        if [[ "$line" == *"pushing..."* ]] || [[ "$line" == *"enc_data_size="* ]]; then
          date +%s > "$heartbeat_file"
        fi
      done < "$log_pipe"
    } &
    reader_pid=$!

    if command -v stdbuf >/dev/null 2>&1; then
      stdbuf -oL -eL ./build/yolov8_stream_pool "$RKNN_MODEL" "$RTSP_URL" "$VIDEO_TYPE" > "$log_pipe" 2>&1 &
    else
      ./build/yolov8_stream_pool "$RKNN_MODEL" "$RTSP_URL" "$VIDEO_TYPE" > "$log_pipe" 2>&1 &
    fi
    app_pid=$!
    app_start_ts="$(date +%s)"
    echo "$app_pid" > "$APP_PID_FILE"

    while kill -0 "$app_pid" 2>/dev/null; do
      if [[ "$stop_requested" -eq 1 ]]; then
        kill "$app_pid" 2>/dev/null || true
        break
      fi

      now_ts="$(date +%s)"
      last_ts="$(cat "$heartbeat_file" 2>/dev/null || echo "$now_ts")"
      if [[ $((now_ts - app_start_ts)) -ge "$STALL_WARMUP_SEC" ]] && [[ $((now_ts - last_ts)) -ge "$STALL_TIMEOUT_SEC" ]]; then
        echo "[WARN] no pushing heartbeat for ${STALL_TIMEOUT_SEC}s, restarting app..."
        kill "$app_pid" 2>/dev/null || true
        sleep 1
        kill -9 "$app_pid" 2>/dev/null || true
        break
      fi
      sleep 1
    done

    set +e
    wait "$app_pid"
    app_ec=$?
    set -e
    rm -f "$APP_PID_FILE"

    wait "$reader_pid" 2>/dev/null || true
    rm -f "$log_pipe" "$heartbeat_file"
  else
    set +e
    ./build/yolov8_stream_pool "$RKNN_MODEL" "$RTSP_URL" "$VIDEO_TYPE"
    app_ec=$?
    set -e
    rm -f "$APP_PID_FILE"
  fi

  if [[ "$stop_requested" -eq 1 ]]; then
    echo "[INFO] app interrupted by signal, exit"
    break
  fi

  if [[ "$AUTO_RESTART" != "1" ]]; then
    echo "[INFO] app exited code=$app_ec, auto restart disabled"
    exit "$app_ec"
  fi

  if [[ "$MAX_RESTARTS" -gt 0 ]]; then
    restart_count=$((restart_count + 1))
    if [[ "$restart_count" -gt "$MAX_RESTARTS" ]]; then
      echo "[ERROR] app exited code=$app_ec, reached MAX_RESTARTS=$MAX_RESTARTS"
      exit "$app_ec"
    fi
  fi

  echo "[WARN] app exited code=$app_ec, restarting in ${RESTART_DELAY_SEC}s..."
  sleep "$RESTART_DELAY_SEC"
done

exit 0
