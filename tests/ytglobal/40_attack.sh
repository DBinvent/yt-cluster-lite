#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] Attacks on cross access: 10_mt.sh's run - its yt-mt, tenant and cells - then attack.sh's A lines
# on them (a cell's rows per user, the door's token and DPoP checks). Settings as 10_mt.sh's.
YTG_THEN=attack.sh exec "$(dirname "${BASH_SOURCE[0]}")/10_mt.sh" "$@"
