#!/bin/bash
# usage: shoot.sh name scenario [wait] [extra capture args]
cd /workspace/work/godot-ryukin
G=/workspace/work/godot-bin/Godot_v4.3-stable_linux.arm64
timeout ${TMO:-110} xvfb-run -a -s "-screen 0 1200x2000x24" $G --path . --rendering-driver opengl3 --resolution 540x960 --fixed-fps ${FPS:-30} --script res://tools/capture.gd -- --out=/workspace/work/godot-ryukin/screenshots/$1.png --scenario=$2 --wait=${3:-3} ${4} 2>&1 | grep -E "ERROR|SCRIPT|SHADER|error|saved" | grep -v -E "ALSA|audio|init_output"
