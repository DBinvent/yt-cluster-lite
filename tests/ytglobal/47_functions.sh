#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] The developer's secrets (SKV) and its functions' calls (functions.sh, the F lines) alone: 50_e2e.sh's node,
# back office and first developer, then these lines and nothing of the rest. Settings as 50_e2e.sh's.
YTG_ONLY=functions.sh YTG_E2E_NAME="${YTG_E2E_NAME:-ytg-fn}" exec "$(dirname "${BASH_SOURCE[0]}")/50_e2e.sh" "$@"
