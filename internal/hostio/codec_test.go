// SPDX-License-Identifier: GPL-3.0-only
// OpenRemote original portions only. Copyright (c) 2026 pepedd864.
// See LICENSE and NOTICE (GPLv3 section 7(b) attribution). No warranty.
// Third-party materials retain their own licenses. See THIRD_PARTY.md.

package hostio

import (
	"slices"
	"strings"
	"testing"
)

func TestAdvertiseTryCodecs(t *testing.T) {
	const sdp = "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\na=group:BUNDLE 0\r\n"
	advertised := AdvertiseTryCodecs(sdp, []string{CodecH265})
	if !strings.Contains(advertised, tryCodecAttribute+CodecH265) {
		t.Fatalf("try codecs missing from the description: %q", advertised)
	}
	if got := TryCodecs(advertised); !slices.Equal(got, []string{CodecH265}) {
		t.Fatalf("try codecs = %v, want [h265]", got)
	}
	// The verified list stays separate: the host only starts a session with a
	// codec both ends verified.
	if got := AdvertisedCodecs(advertised); got != nil {
		t.Fatalf("verified codecs = %v, want none", got)
	}
	if got := TryCodecs(sdp); got != nil {
		t.Fatalf("try codecs of a plain description = %v, want none", got)
	}
	if got := AdvertiseTryCodecs(sdp, nil); got != sdp {
		t.Fatalf("an empty try list changed the description")
	}
}

func TestCompatibleVideoCodecsWithTry(t *testing.T) {
	host := []string{CodecH265, CodecH264}
	// The viewer verified H.264 only and offers H.265 for a manual attempt.
	got := CompatibleVideoCodecsWithTry(host, []string{CodecH264}, []string{CodecH265})
	if !slices.Equal(got, []string{CodecH265, CodecH264}) {
		t.Fatalf("candidates = %v, want [h265 h264]", got)
	}
	// The verified list alone must not contain H.265.
	if verified := CompatibleVideoCodecs(host, []string{CodecH264}); !slices.Equal(verified, []string{CodecH264}) {
		t.Fatalf("verified = %v, want [h264]", verified)
	}
	// A viewer that verified H.265 offers it once.
	got = CompatibleVideoCodecsWithTry(host, []string{CodecH265, CodecH264}, []string{CodecH265})
	if !slices.Equal(got, []string{CodecH265, CodecH264}) {
		t.Fatalf("candidates = %v, want [h265 h264]", got)
	}
	// The host has no H.265 encoder, so the viewer cannot offer it.
	got = CompatibleVideoCodecsWithTry([]string{CodecH264}, []string{CodecH264}, []string{CodecH265})
	if !slices.Equal(got, []string{CodecH264}) {
		t.Fatalf("candidates = %v, want [h264]", got)
	}
}
