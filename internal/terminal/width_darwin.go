// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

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
