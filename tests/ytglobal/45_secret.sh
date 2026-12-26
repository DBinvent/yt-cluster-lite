#!/usr/bin/env bash
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
# [ytglobal] A user's own secrets beside MySQL and PostgreSQL (secret.sh), after 10_mt.sh's own checks on the same yt-mt.
YTG_THEN=secret.sh exec "$(dirname "${BASH_SOURCE[0]}")/10_mt.sh" "$@"
