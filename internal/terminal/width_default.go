// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

//go:build !darwin || ios || !cgo

package terminal

// ConPTY and older hosts do not provide POSIX wcwidth. Keep xterm's
// Unicode 15 grapheme handling unless the host supplies a scalar table.
func hostWidths() []uint32 { return nil }

func shellWidthOverrides() []uint32 { return nil }
