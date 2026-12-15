#!/bin/bash
set -euo pipefail
cd "${HOME}/site/wwwroot"
exec node maintenance.js
