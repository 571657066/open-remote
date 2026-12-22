// SPDX-License-Identifier: CPAL-1.0
// OpenRemote original portions only. See THIRD_PARTY.md.
// The contents of this file are subject to the Common Public Attribution License Version
// 1.0 (the "License"); you may not use this file except in compliance with the License.
// You may obtain a copy of the License at https://opensource.org/license/CPAL-1.0. The
// License is based on the Mozilla Public License Version 1.1 but Sections 14 and 15 have
// been added to cover use of software over a computer network and provide for limited
// attribution for the Original Developer. In addition, Exhibit A has been modified to be
// consistent with Exhibit B.
// Software distributed under the License is distributed on an "AS IS" basis, WITHOUT
// WARRANTY OF ANY KIND, either express or implied. See the License for the specific
// language governing rights and limitations under the License.
// The Original Code is OpenRemote (original portions only).
// The Original Developer is not the Initial Developer and is __________. If left blank,
// the Original Developer is the Initial Developer.
// The Initial Developer of the Original Code is pepedd864. All portions of the code
// written by pepedd864 are Copyright (c) 2026 pepedd864. All Rights Reserved.
// Contributor ______________________.

//go:build darwin && !ios && cgo

package terminal

/*
#include <stdint.h>
#include <wchar.h>
#include <xlocale.h>

// Never change the process-global locale of the Go host. Encode transitions
// only. Width 3 means "not printable in libc", left to the Unicode provider.
static int or_width_runs(const char *name, uint32_t *out, int capacity) {
    locale_t loc = newlocale(LC_CTYPE_MASK, name, NULL);
    if (!loc) return 0;
    int count = 0, previous = -1;
    for (int c = 0; c <= 0x10ffff; ++c) {
        int width = wcwidth_l((wchar_t)c, loc);
        if (width < 0 || width > 2) width = 3;
        if (width != previous) {
            if (count == capacity) { count = 0; break; }
            out[count++] = (uint32_t)((c << 2) | width);
            previous = width;
        }
    }
    freelocale(loc);
    return count;
}
*/
import "C"
import (
	"context"
	"os/exec"
	"sync"
	"time"
	"unsafe"
)

// A 4096-run profile fits in one 48 KiB DataChannel message even as JSON.
var hostWidths = sync.OnceValue(func() []uint32 {
	name := []byte(shellLocale + "\x00")
	buf := make([]uint32, 4096)
	n := int(C.or_width_runs((*C.char)(unsafe.Pointer(&name[0])), (*C.uint32_t)(&buf[0]), C.int(len(buf))))
	return buf[:n:n]
})

// Apple's zsh ships its own width rules for emoji. For example a regional
// indicator is 2 in zsh but 1 in libc on macOS 15. Never evaluate a user
// profile or a configured third-party shell to discover these differences.
var shellWidthOverrides = sync.OnceValue(func() []uint32 {
	if loginShell() != "/bin/zsh" {
		return nil
	}
	runs := hostWidths()
	if len(runs) == 0 {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	args := []string{"-dfc", `for s in "$@"; do print -rn -- ${(m)#s}; done`, "openremote-width"}
	var scalars []uint32
	for _, pair := range [][2]uint32{{0x2000, 0x2bff}, {0xfe00, 0xfe0f}, {0x1f000, 0x1faff}, {0xe0020, 0xe007f}} {
		for c := pair[0]; c <= pair[1]; c++ {
			scalars = append(scalars, c)
			args = append(args, string(rune(c)))
		}
	}
	cmd := exec.CommandContext(ctx, "/bin/zsh", args...)
	cmd.Env = []string{"PATH=/usr/bin:/bin", "LANG=" + shellLocale, "LC_ALL=" + shellLocale, "TERM=xterm-256color"}
	data, err := cmd.Output()
	if err != nil || len(data) != len(scalars) {
		return nil
	}
	var diff []uint32
	j := 0
	for i, c := range scalars {
		for j+1 < len(runs) && runs[j+1]>>2 <= c {
			j++
		}
		w := uint32(data[i] - '0')
		// zsh reports zero for unassigned characters. Don't fold these into
		// their neighbour; only combine marks already zero-width in libc.
		if w > 0 && w <= 2 && w != runs[j]&3 {
			diff = append(diff, c<<2|w)
		}
	}
	if len(diff) > 1024 {
		return nil
	}
	return diff
})
