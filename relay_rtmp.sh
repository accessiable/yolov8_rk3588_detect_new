#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"
RUNTIME_DIR="$ROOT_DIR/.runtime"
mkdir -p "$RUNTIME_DIR"
RELAY_PID_FILE="$RUNTIME_DIR/relay_rtmp.pid"
: "${RELAY_DUPLICATE_MODE:=restart}"  # restart|skip|allow

stop_existing_relay() {
  local pid="$1"
  echo "[relay] stopping existing relay pid=$pid"
  kill "$pid" 2>/dev/null || true
  for _ in 1 2 3 4 5; do
    if ! kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
    sleep 1
  done
  kill -9 "$pid" 2>/dev/null || true
}

if [[ -f "$RELAY_PID_FILE" ]]; then
  old_pid="$(cat "$RELAY_PID_FILE" 2>/dev/null || true)"
  if [[ "$old_pid" == "$$" ]]; then
    old_pid=""
  fi
  if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
    old_cmd="$(ps -o cmd= -p "$old_pid" 2>/dev/null || true)"
    if [[ "$old_cmd" == *"relay_rtmp.sh"* ]]; then
      case "$RELAY_DUPLICATE_MODE" in
        skip)
          echo "[relay] relay_rtmp is already running. skip duplicate start."
          exit 0
          ;;
        restart)
          stop_existing_relay "$old_pid"
          ;;
        allow)
          ;;
        *)
          echo "[relay] invalid RELAY_DUPLICATE_MODE=$RELAY_DUPLICATE_MODE, use restart|skip|allow"
          exit 2
          ;;
      esac
    fi
  fi
fi

echo "$$" > "$RELAY_PID_FILE"
cleanup_relay_pid() {
  cur_pid="$(cat "$RELAY_PID_FILE" 2>/dev/null || true)"
  if [[ "$cur_pid" == "$$" ]]; then
    rm -f "$RELAY_PID_FILE"
  fi
}
trap cleanup_relay_pid EXIT

# Source and destination RTMP URLs (override by env)
: "${SRC_RTMP:=rtmp://192.168.5.6:1935/live/test}"
: "${DST_RTMP:=rtmp://60.205.228.227:1935/live/livestream2}"

# Transcode and pacing options
: "${FPS:=25}"
: "${GOP:=50}"
: "${VIDEO_PRESET:=ultrafast}"
: "${AUDIO_BITRATE:=128k}"
: "${LOG_FILE:=./relay_rtmp.log}"
: "${RELAY_STALL_WATCHDOG:=1}"
: "${RELAY_STALL_TIMEOUT_SEC:=20}"

# Reconnect behavior
: "${RETRY_DELAY_SEC:=2}"
: "${MAX_RETRIES:=0}"  # 0 means infinite

retry_count=0
stop_requested=0

trap 'stop_requested=1' INT TERM

echo "[relay] SRC_RTMP=$SRC_RTMP"
echo "[relay] DST_RTMP=$DST_RTMP"
echo "[relay] log file=$LOG_FILE"
echo "[relay] stall watchdog=$RELAY_STALL_WATCHDOG timeout=${RELAY_STALL_TIMEOUT_SEC}s"

while true; do
  if [[ "$stop_requested" -eq 1 ]]; then
    echo "[relay] stop signal received, exit"
    break
  fi

  start_ts="$(date '+%F %T')"
  echo "[$start_ts] [relay] starting ffmpeg..." | tee -a "$LOG_FILE"

  # Notes:
  # - map 0:a? allows source with or without audio.
  # - tune zerolatency reduces buffering for live relay.
  set +e
  if [[ "$RELAY_STALL_WATCHDOG" == "1" ]]; then
    progress_file="$(mktemp /tmp/relay_progress.XXXXXX)"
    ffmpeg -hide_banner -loglevel info \
      -fflags +igndts \
      -max_delay 500000 \
      -i "$SRC_RTMP" \
      -map 0:v:0 -map 0:a? \
      -c:v libx264 -preset "$VIDEO_PRESET" \
      -r "$FPS" -g "$GOP" \
      -c:a aac -ar 44100 -b:a "$AUDIO_BITRATE" \
      -progress "$progress_file" -nostats \
      -f flv "$DST_RTMP" \
      >> "$LOG_FILE" 2>&1 &
    ffmpeg_pid=$!

    last_progress_ts="$(date +%s)"
    while kill -0 "$ffmpeg_pid" 2>/dev/null; do
      if [[ "$stop_requested" -eq 1 ]]; then
        kill "$ffmpeg_pid" 2>/dev/null || true
        break
      fi

      if [[ -f "$progress_file" ]]; then
        progress_mtime="$(stat -c %Y "$progress_file" 2>/dev/null || echo "$last_progress_ts")"
        if [[ "$progress_mtime" -gt "$last_progress_ts" ]]; then
          last_progress_ts="$progress_mtime"
        fi
      fi

      now_ts="$(date +%s)"
      if [[ $((now_ts - last_progress_ts)) -ge "$RELAY_STALL_TIMEOUT_SEC" ]]; then
        echo "[$(date '+%F %T')] [relay] no ffmpeg progress for ${RELAY_STALL_TIMEOUT_SEC}s, restarting..." | tee -a "$LOG_FILE"
        kill "$ffmpeg_pid" 2>/dev/null || true
        sleep 1
        kill -9 "$ffmpeg_pid" 2>/dev/null || true
        break
      fi
      sleep 1
    done

    wait "$ffmpeg_pid"
    ec=$?
    rm -f "$progress_file"
  else
    ffmpeg -hide_banner -loglevel info \
      -fflags +igndts \
      -max_delay 500000 \
      -i "$SRC_RTMP" \
      -map 0:v:0 -map 0:a? \
      -c:v libx264 -preset "$VIDEO_PRESET" \
      -r "$FPS" -g "$GOP" \
      -c:a aac -ar 44100 -b:a "$AUDIO_BITRATE" \
      -f flv "$DST_RTMP" \
      2>&1 | tee -a "$LOG_FILE"
    ec=${PIPESTATUS[0]}
  fi
  set -e

  end_ts="$(date '+%F %T')"
  echo "[$end_ts] [relay] ffmpeg exited code=$ec" | tee -a "$LOG_FILE"

  if [[ "$stop_requested" -eq 1 ]]; then
    echo "[$end_ts] [relay] stop requested, quit retry loop" | tee -a "$LOG_FILE"
    break
  fi

  if [[ "$MAX_RETRIES" -gt 0 ]]; then
    retry_count=$((retry_count + 1))
    if [[ "$retry_count" -ge "$MAX_RETRIES" ]]; then
      echo "[$end_ts] [relay] reached MAX_RETRIES=$MAX_RETRIES, stop." | tee -a "$LOG_FILE"
      exit "$ec"
    fi
  fi

  echo "[$end_ts] [relay] retry in ${RETRY_DELAY_SEC}s..." | tee -a "$LOG_FILE"
  sleep "$RETRY_DELAY_SEC"
done

exit 0
