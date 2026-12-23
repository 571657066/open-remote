// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

import (
	"fmt"
	"strconv"
)

// A sampled frame carries this standard user_data_unregistered SEI in its
// own access unit. Hexadecimal avoids emulation-prevention/start-code bytes.
// H means the timestamp is on the host clock; L means the viewer has mapped
// it to its clock. Older decoders ignore the SEI. AV1 uses a different wire
// format and is deliberately not covered by this marker.
var frameTimingUUID = []byte("OpenRemoteTimeV1")

const frameTimingBodySize = 26 // domain, source, 16 hex us, 8 hex error us

// Unix microseconds in a generous range around supported device clocks.
const MinFrameUnixUs int64 = 100_000_000_000_000
const MaxFrameUnixUs int64 = 10_000_000_000_000_000

type FrameTiming struct {
	Domain  byte
	Source  byte
	TimeUs  int64
	ErrorUs uint32
}

func parseTimingBody(body []byte) (FrameTiming, bool) {
	if len(body) != frameTimingBodySize || (body[0] != 'H' && body[0] != 'L') || (body[1] != 's' && body[1] != 'd' && body[1] != 'c') {
		return FrameTiming{}, false
	}
	t, e1 := strconv.ParseUint(string(body[2:18]), 16, 63)
	e, e2 := strconv.ParseUint(string(body[18:26]), 16, 32)
	if e1 != nil || e2 != nil || t < uint64(MinFrameUnixUs) || t > uint64(MaxFrameUnixUs) {
		return FrameTiming{}, false
	}
	return FrameTiming{Domain: body[0], Source: body[1], TimeUs: int64(t), ErrorUs: uint32(e)}, true
}

// MapFrameTiming changes a host timestamp into a local one in place. It does
// not touch unmarked frames. mapper must decline stale or unsuitable clocks.
func MapFrameTiming(frame []byte, mapper func(FrameTiming) (int64, uint32, bool)) bool {
	changed := false
	// Native senders place the marker first; do not scan the full compressed
	// picture on every unsampled frame.
	if len(frame) > 4096 {
		frame = frame[:4096]
	}
	seiPayloads(frame, frameTimingUUID, func(body []byte) bool {
		t, ok := parseTimingBody(body)
		if !ok || t.Domain != 'H' {
			return false
		}
		local, errorUs, ok := mapper(t)
		if !ok || local <= 0 {
			return true
		}
		mapped := fmt.Sprintf("L%c%016x%08x", t.Source, uint64(local), errorUs)
		copy(body, mapped)
		changed = true
		return true
	})
	return changed
}

// FrameTimingIn is also useful for interoperability tests and diagnostics.
func FrameTimingIn(frame []byte) (FrameTiming, bool) {
	var t FrameTiming
	var ok bool
	seiPayloads(frame, frameTimingUUID, func(body []byte) bool {
		t, ok = parseTimingBody(body)
		return ok
	})
	return t, ok
}
