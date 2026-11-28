#!/bin/bash

cd `dirname $0`
cd ..

echo "[STOP EXISTING NODES (IF ANY), TO AVOID CONFILICT]"
./scripts/stop.sh

source /opt/ros/humble/setup.bash
source ./install/setup.bash
export FASTRTPS_DEFAULT_PROFILES_FILE=./configs/fastdds.xml

RUN_TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
RUN_LOG_DIR="./runtime_log/${RUN_TIMESTAMP}"
mkdir -p "$RUN_LOG_DIR"

echo "[RUNTIME LOG DIR: $RUN_LOG_DIR]"

echo "[START ROBOCUP NODES]"
echo "[START VISION]"

nohup ros2 launch vision launch.py sim:=true > "$RUN_LOG_DIR/vision.log" 2>&1 &
# nohup ros2 launch detection_converter detection_converter.launch.py > vision.log 2>&1 &
echo "[START BRAIN]"
nohup ros2 launch brain launch.py sim:=true "$@" > "$RUN_LOG_DIR/brain.log" 2>&1 &
echo "[START GAME_CONTROLLER]"
nohup ros2 launch game_controller launch.py sim:=true > "$RUN_LOG_DIR/game_controller.log" 2>&1 &
echo "[DONE]"
