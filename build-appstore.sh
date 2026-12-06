#!/bin/bash
# App Store 版构建快捷入口，等价于 APP_STORE=1 ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
APP_STORE=1 exec ./build.sh
