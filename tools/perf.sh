#!/bin/bash
# usage: perf.sh [project dir] [phase] [quality]
D=${1:-/workspace/work/godot-ryukin}
G=/workspace/work/godot-bin/Godot_v4.3-stable_linux.arm64
cd $D
timeout ${TMO:-110} xvfb-run -a -s "-screen 0 1200x2000x24" $G --path . --rendering-driver opengl3 --resolution ${RES:-540x960} --script res://tools/perf.gd -- --phase=${2:-stir} ${3:+--quality=$3} 2>&1 | grep -E "PERF|SCRIPT ERROR|Parse"
