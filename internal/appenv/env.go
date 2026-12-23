// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

// Package appenv reads process configuration shared by the Open Remote service and helpers.
package appenv

import "os"

// Get reads the OPENREMOTE_ setting for name.
func Get(name string) string {
	return os.Getenv("OPENREMOTE_" + name)
}
