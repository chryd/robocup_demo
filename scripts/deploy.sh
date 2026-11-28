#!/bin/bash

# ============================================================================
# Simple Robot Deployment Script
# Zips the project and deploys it to the robot via SCP
# ============================================================================

# Exit on error
set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# ============================================================================
# Main Script
# ============================================================================

SCRIPT_START_TS=$(date +%s)

# Always remove temp archives on exit (success, error, or Ctrl+C).
cleanup() {
    rm -f "$NAOVA_TAR_PATH" "$SDK_TAR_PATH" "$REMOTE_SCRIPT_PATH"
}
trap cleanup EXIT

# Check if IP is provided
if [[ -z "$1" ]]; then
    log_error "Usage: $0 <robot_ip> [--start | --no-start]"
    echo "Examples:"
    echo "  $0 192.168.0.102            # starts by default"
    echo "  $0 192.168.0.102 --no-start # deploy only, do not start"
    exit 1
fi

ROBOT_IP="$1"
START_FLAG="${2:---start}" # Default is to start the robot if no 2nd argument is given
if [[ "$START_FLAG" != "--start" && "$START_FLAG" != "--no-start" ]]; then
    log_error "Invalid option: $START_FLAG"
    log_error "Usage: $0 <robot_ip> [--start | --no-start]"
    echo "Examples:"
    echo "  $0 192.168.0.102            # starts by default"
    echo "  $0 192.168.0.102 --no-start # deploy only, do not start"
    exit 1
fi
ROBOT_USER="booster"
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Expect booster_robotics_sdk to be a sibling of NaovaCodeK1 on the local machine.
SDK_ROOT="$(cd "$PROJECT_ROOT/.." && pwd)/booster_robotics_sdk"
NAOVA_TAR_NAME="NaovaCodeK1.tar.gz"
NAOVA_TAR_PATH="/tmp/$NAOVA_TAR_NAME"
SDK_TAR_NAME="booster_robotics_sdk.tar.gz"
SDK_TAR_PATH="/tmp/$SDK_TAR_NAME"
REMOTE_SCRIPT_NAME="naova_deploy_$$.sh"
REMOTE_SCRIPT_PATH="/tmp/$REMOTE_SCRIPT_NAME"
# Mirror .gitignore to keep local artifacts/configs out of the deployment zips.
TAR_EXCLUDES=(
    --exclude="build/*"
    --exclude="install/*"
    --exclude="log/*"
    --exclude=".git/*"
    --exclude=".vscode/*"
    --exclude="__pycache__/*"
    --exclude="*.egg-info/*"
    --exclude="*.log"
    --exclude="*.py[cod]"
    --exclude="vision_local.yaml"
    --exclude="config_local.yaml"
    --exclude="third_party/onnxruntime-linux-x64-1.23.2.tgz"
    --exclude="third_party/onnxruntime-linux-x64-1.23.2/*"
    --exclude="third_party_aarch64/onnxruntime-linux-aarch64-1.23.2.tgz"
    --exclude="third_party_aarch64/onnxruntime-linux-aarch64-1.23.2/*"
)

# ============================================================================
# Deploy NaovaCodeK1
# ============================================================================

# Step 1: Create zip for NaovaCodeK1
log_info "Creating project archive: $NAOVA_TAR_PATH"
if ! cd "$PROJECT_ROOT"; then
    log_error "Project root not found: $PROJECT_ROOT"
    exit 1
fi
if tar -czf "$NAOVA_TAR_PATH" "${TAR_EXCLUDES[@]}" -C "$PROJECT_ROOT" . > /dev/null 2>&1; then
    ARCHIVE_SIZE=$(du -h "$NAOVA_TAR_PATH" | cut -f1)
    log_success "Project archived ($ARCHIVE_SIZE)"
else
    log_error "Failed to create project archive"
    exit 1
fi

# Step 2: Create zip for booster_robotics_sdk
log_info "Creating SDK archive: $SDK_TAR_PATH"
if [[ ! -d "$SDK_ROOT" ]]; then
    log_error "SDK folder not found: $SDK_ROOT"
    log_error "Expected booster_robotics_sdk to be next to NaovaCodeK1"
    exit 1
fi
if tar -czf "$SDK_TAR_PATH" "${TAR_EXCLUDES[@]}" -C "$SDK_ROOT" . > /dev/null 2>&1; then
    SDK_ARCHIVE_SIZE=$(du -h "$SDK_TAR_PATH" | cut -f1)
    log_success "SDK archived ($SDK_ARCHIVE_SIZE)"
else
    log_error "Failed to create SDK archive"
    exit 1
fi

# Step 3: Create a temporary script for remote execution
cat <<'EOF' > "$REMOTE_SCRIPT_PATH"
set -e
sudo -v
cd ~/Workspace
if [[ -d NaovaCodeK1 ]]; then
    backup_ts=$(date +%Y%m%d_%H%M%S)
    backup_dir=~/Workspace/NaovaCodeK1_History
    backup_tar="$backup_dir/NaovaCodeK1_${backup_ts}.tar.gz"
    mkdir -p "$backup_dir"
    echo "Backing up existing NaovaCodeK1 to $backup_tar"
    tar -czf "$backup_tar" \
        --exclude="NaovaCodeK1/build/*" \
        --exclude="NaovaCodeK1/install/*" \
        --exclude="NaovaCodeK1/log/*" \
        --exclude="NaovaCodeK1/.git/*" \
        -C ~/Workspace NaovaCodeK1 \
        > /dev/null 2>&1
fi
mkdir -p NaovaCodeK1
tar -xzf "$NAOVA_TAR_NAME" -C NaovaCodeK1
rm -f "$NAOVA_TAR_NAME"
mkdir -p booster_robotics_sdk
tar -xzf "$SDK_TAR_NAME" -C booster_robotics_sdk
rm -f "$SDK_TAR_NAME"
cd ~/Workspace/booster_robotics_sdk
sudo ./install.sh
cd ~/Workspace/NaovaCodeK1
source /opt/ros/humble/setup.bash
./scripts/build.sh
source install/setup.bash
if [[ "$START_FLAG" == "--start" ]]; then
    cd ~/Workspace/NaovaCodeK1/scripts
    if ./start.sh; then
        echo "NaovaCodeK1 Start.sh script completed"
    else
        echo "NaovaCodeK1 Start.sh script failed"
        exit 1
    fi
else
    echo "Skipping start.sh because --no-start was passed."
fi
EOF

# Step 4: Transfer archives and script via SCP
log_info "Transferring archives and script to $ROBOT_USER@$ROBOT_IP:~/Workspace"
if scp -r "$NAOVA_TAR_PATH" "$SDK_TAR_PATH" "$REMOTE_SCRIPT_PATH" "$ROBOT_USER@$ROBOT_IP:~/Workspace/"; then
    log_success "Files transferred"
else
    log_error "SCP transfer failed"
    exit 1
fi

# Step 5: Run remote steps directly (not piped) so sudo can use the terminal
log_info "Running remote deployment steps..."
if ssh -t "$ROBOT_USER@$ROBOT_IP" "export NAOVA_TAR_NAME='$NAOVA_TAR_NAME' SDK_TAR_NAME='$SDK_TAR_NAME' START_FLAG='$START_FLAG'; bash ~/Workspace/$REMOTE_SCRIPT_NAME"; then
    log_success "Remote deployment complete"
else
    log_error "Remote deployment failed"
    # Attempt cleanup on failure, but don't exit script since it already failed
    ssh "$ROBOT_USER@$ROBOT_IP" "rm -f ~/Workspace/$REMOTE_SCRIPT_NAME" >/dev/null 2>&1 || true
    exit 1
fi

# Clean up remote script
ssh "$ROBOT_USER@$ROBOT_IP" "rm -f ~/Workspace/$REMOTE_SCRIPT_NAME" >/dev/null 2>&1 || true

SCRIPT_END_TS=$(date +%s)
SCRIPT_DURATION=$((SCRIPT_END_TS - SCRIPT_START_TS))
log_success "Total script time: ${SCRIPT_DURATION}s"