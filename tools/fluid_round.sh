#!/bin/bash
# usage: fluid_round.sh prefix group   (group 1..3; each fits a 2-minute shell)
#   1: swirl before / during   2: after / tap   3: calm / night   sheet: build sheets
# Captures run with --fixed-fps 30, so scripted timings are game time.
cd /workspace/work/godot-ryukin
P=$1
case $2 in
1) bash tools/shoot.sh ${P}_before swirl 1.9 & bash tools/shoot.sh ${P}_during swirl 2.95 --fluid=$PWD/screenshots/${P}_fluid.png & wait ;;
2) bash tools/shoot.sh ${P}_after swirl 3.7 & bash tools/shoot.sh ${P}_tap swirl_tap 3.75 & wait ;;
3) bash tools/shoot.sh ${P}_calm swirl 6.6 & bash tools/shoot.sh ${P}_night night_swirl 3.1 & wait ;;
sheet)
python3 tools/sheet.py screenshots/${P}_sheet.png screenshots/${P}_before.png screenshots/${P}_during.png screenshots/${P}_after.png screenshots/${P}_calm.png
python3 tools/sheet.py screenshots/${P}_sheet2.png screenshots/${P}_tap.png screenshots/${P}_night.png ;;
esac
