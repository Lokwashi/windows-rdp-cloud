#!/bin/bash
# Keep the xrdp PipeWire sink available and move active streams to it.
#
# xrdp-chansrv exports XRDP_PULSE_SINK_SOCKET / XRDP_PULSE_SOURCE_SOCKET as
# socket file names relative to XRDP_SOCKET_PATH.  The PipeWire xrdp module
# must run inside a PipeWire daemon started with those same variables.

RUNTIME=/run/user/1002
export XDG_RUNTIME_DIR="$RUNTIME"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$RUNTIME/bus"
export HOME="/home/$(id -un)"
LOG=/tmp/xrdp-audio-watch.log
LOCK=/tmp/xrdp-audio-watch.lock

exec 9>"$LOCK"
if ! flock -n 9; then
  exit 0
fi

log() {
  echo "$(date -Is) $*" >> "$LOG" 2>/dev/null || true
}

log "watcher started"

read_xrdp_session() {
  XRDP_PID=""
  XRDP_DISPLAY=""
  XRDP_SESSION=""
  XRDP_SOCKET_PATH=""
  XRDP_SINK_NAME=""
  XRDP_SOURCE_NAME=""
  XRDP_OUT_SOCKET=""
  XRDP_IN_SOCKET=""

  local pid display session sockpath sinkname sourcename dnum
  for pid in $(pgrep -x xrdp-chansrv 2>/dev/null); do
    display=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^DISPLAY=//p')
    session=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^XRDP_SESSION=//p')
    sockpath=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^XRDP_SOCKET_PATH=//p')
    sinkname=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^XRDP_PULSE_SINK_SOCKET=//p')
    sourcename=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^XRDP_PULSE_SOURCE_SOCKET=//p')

    [ -n "$display" ] || continue
    [ -n "$sockpath" ] || continue

    dnum=${display#:}
    dnum=${dnum%%.*}
    display=":$dnum"

    # xrdp normally provides relative names.  Accept an absolute value too,
    # but normalize it to a basename because the module joins it to the path.
    [ -n "$sinkname" ] || sinkname="xrdp_chansrv_audio_out_socket_$dnum"
    [ -n "$sourcename" ] || sourcename="xrdp_chansrv_audio_in_socket_$dnum"
    sinkname=$(basename "$sinkname")
    sourcename=$(basename "$sourcename")

    if [ -S "$sockpath/$sinkname" ]; then
      XRDP_PID="$pid"
      XRDP_DISPLAY="$display"
      XRDP_SESSION="$session"
      XRDP_SOCKET_PATH="$sockpath"
      XRDP_SINK_NAME="$sinkname"
      XRDP_SOURCE_NAME="$sourcename"
      XRDP_OUT_SOCKET="$sockpath/$sinkname"
      XRDP_IN_SOCKET="$sockpath/$sourcename"
      return 0
    fi
  done

  return 1
}

pipewire_env_matches() {
  local pw_pid env_file
  pw_pid=$(pgrep -x pipewire 2>/dev/null | head -n1)
  [ -n "$pw_pid" ] || return 1
  env_file="/proc/$pw_pid/environ"

  tr '\0' '\n' < "$env_file" 2>/dev/null | grep -q "^XRDP_SOCKET_PATH=$XRDP_SOCKET_PATH\$" || return 1
  tr '\0' '\n' < "$env_file" 2>/dev/null | grep -q "^XRDP_PULSE_SINK_SOCKET=$XRDP_SINK_NAME\$" || return 1
  tr '\0' '\n' < "$env_file" 2>/dev/null | grep -q "^XRDP_PULSE_SOURCE_SOCKET=$XRDP_SOURCE_NAME\$" || return 1
  return 0
}

start_audio_daemons() {
  log "starting PipeWire audio stack for display=$XRDP_DISPLAY session=$XRDP_SESSION"

  pkill -x pipewire-pulse 2>/dev/null || true
  pkill -x wireplumber 2>/dev/null || true
  pkill -x pipewire 2>/dev/null || true
  sleep 2

  env \
    HOME="$HOME" \
    XDG_RUNTIME_DIR="$RUNTIME" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    DISPLAY="$XRDP_DISPLAY" \
    XRDP_SESSION="$XRDP_SESSION" \
    XRDP_SOCKET_PATH="$XRDP_SOCKET_PATH" \
    XRDP_PULSE_SINK_SOCKET="$XRDP_SINK_NAME" \
    XRDP_PULSE_SOURCE_SOCKET="$XRDP_SOURCE_NAME" \
    PIPEWIRE_DEBUG=3 \
    bash -c 'nohup pipewire >>/tmp/pipewire-watch.log 2>&1 &'
  sleep 3

  env \
    HOME="$HOME" \
    XDG_RUNTIME_DIR="$RUNTIME" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    DISPLAY="$XRDP_DISPLAY" \
    XRDP_SESSION="$XRDP_SESSION" \
    XRDP_SOCKET_PATH="$XRDP_SOCKET_PATH" \
    XRDP_PULSE_SINK_SOCKET="$XRDP_SINK_NAME" \
    XRDP_PULSE_SOURCE_SOCKET="$XRDP_SOURCE_NAME" \
    bash -c 'nohup pipewire-pulse >>/tmp/pipewire-pulse-watch.log 2>&1 &'
  sleep 2

  env \
    HOME="$HOME" \
    XDG_RUNTIME_DIR="$RUNTIME" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    DISPLAY="$XRDP_DISPLAY" \
    XRDP_SESSION="$XRDP_SESSION" \
    XRDP_SOCKET_PATH="$XRDP_SOCKET_PATH" \
    XRDP_PULSE_SINK_SOCKET="$XRDP_SINK_NAME" \
    XRDP_PULSE_SOURCE_SOCKET="$XRDP_SOURCE_NAME" \
    bash -c 'nohup wireplumber >>/tmp/wireplumber-watch.log 2>&1 &'
  sleep 2
}

load_xrdp_module() {
  local sinks
  sinks=$(pactl list short sinks 2>/dev/null || true)
  if printf '%s\n' "$sinks" | grep -q 'xrdp-sink'; then
    return 0
  fi

  log "loading xrdp module for display=$XRDP_DISPLAY session=$XRDP_SESSION"
  env \
    HOME="$HOME" \
    XDG_RUNTIME_DIR="$RUNTIME" \
    DBUS_SESSION_BUS_ADDRESS="$DBUS_SESSION_BUS_ADDRESS" \
    DISPLAY="$XRDP_DISPLAY" \
    XRDP_SESSION="$XRDP_SESSION" \
    XRDP_SOCKET_PATH="$XRDP_SOCKET_PATH" \
    XRDP_PULSE_SINK_SOCKET="$XRDP_SINK_NAME" \
    XRDP_PULSE_SOURCE_SOCKET="$XRDP_SOURCE_NAME" \
    /usr/libexec/pipewire-module-xrdp/load_pw_modules.sh >>"$LOG" 2>&1 || true
  sleep 3
}

while true; do
  if read_xrdp_session; then
    chmod 666 "$XRDP_OUT_SOCKET" "$XRDP_IN_SOCKET" 2>/dev/null || true

    if ! pgrep -x pipewire >/dev/null 2>&1 || ! pipewire_env_matches; then
      start_audio_daemons
    fi

    load_xrdp_module

    pactl set-default-sink xrdp-sink >/dev/null 2>&1 || true
    pactl set-default-source xrdp-source >/dev/null 2>&1 || true
    pactl set-sink-mute xrdp-sink false >/dev/null 2>&1 || true
    pactl set-sink-volume xrdp-sink 100% >/dev/null 2>&1 || true

    for id in $(pactl list short sink-inputs 2>/dev/null | awk '{print $1}'); do
      pactl set-sink-input-mute "$id" false >/dev/null 2>&1 || true
      pactl move-sink-input "$id" xrdp-sink >/dev/null 2>&1 || true
    done
  fi

  sleep 5
done
