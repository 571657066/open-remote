// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build (!darwin && !windows) || ios

package rtc

import "context"

// Android delivers default network changes through the viewer command pipe.
func networkChanges(context.Context) <-chan struct{} { return nil }
