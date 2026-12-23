// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build android || ios

package terminal

import "os"

func privateDirectory(string) error         { return os.ErrPermission }
func openConsole(int, int) (console, error) { return nil, os.ErrPermission }
